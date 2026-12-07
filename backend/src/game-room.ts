import { DurableObject } from "cloudflare:workers";
import {
  addPlayer,
  advance,
  closeQuestion,
  everyoneAnswered,
  findByToken,
  GameError,
  hostView,
  newGame,
  playerView,
  submitAnswer,
  type GameSettings,
  type GameState,
  type Question,
} from "./game-logic";
import type { Bindings } from "./types";

// One GameRoom per game code (`GAME_ROOMS.idFromName(code)`): the single
// place a game's state lives while it's being played. Every screen - the
// host's TV and each player's phone - holds a WebSocket to it, sends small
// commands ("next", "join", "answer") and gets back a full snapshot of its
// own view after every change (see game-logic.ts's hostView/playerView).
//
// Uses the WebSocket Hibernation API (ctx.acceptWebSocket) so an idle
// lobby costs nothing: the object can be evicted from memory between
// messages, which is why state is always re-read through load() and who's
// behind each socket is kept in the socket's attachment, not in a field.

type Attachment =
  | { role: "host" }
  | { role: "pending" }
  | { role: "player"; playerId: string };

type ClientMessage =
  | { type: "next" }
  | { type: "join"; name?: unknown; token?: unknown }
  | { type: "answer"; choice?: unknown };

const STATE_KEY = "state";

export class GameRoom extends DurableObject<Bindings> {
  private cached: GameState | null | undefined;

  /** Called once by POST /games right after picking a fresh code. */
  async init(args: {
    code: string;
    hostKey: string;
    questions: Question[];
    settings: Partial<GameSettings>;
  }): Promise<{ ok: true } | { ok: false; code: "code_in_use" }> {
    if (await this.load()) return { ok: false, code: "code_in_use" };
    this.cached = newGame({ ...args, now: Date.now() });
    await this.save();
    return { ok: true };
  }

  /** Lets the join screen check a code before asking for a name. */
  async info(): Promise<{ exists: boolean; phase?: string }> {
    const state = await this.load();
    return state ? { exists: true, phase: state.phase } : { exists: false };
  }

  async fetch(request: Request): Promise<Response> {
    if (request.headers.get("Upgrade") !== "websocket") {
      return new Response("Expected a WebSocket upgrade.", { status: 426 });
    }
    const state = await this.load();
    if (!state) return new Response("Game not found.", { status: 404 });

    // The host proves itself with the hostKey POST /games returned (a
    // browser can't set an Authorization header on a WebSocket, and the
    // passphrase itself never goes into a URL). Anyone else connects as
    // "pending" and becomes a player by sending {type: "join"}.
    const url = new URL(request.url);
    let attachment: Attachment = { role: "pending" };
    if (url.searchParams.get("role") === "host") {
      if (url.searchParams.get("hostKey") !== state.hostKey) {
        return new Response("Wrong host key.", { status: 403 });
      }
      attachment = { role: "host" };
    }

    const [client, server] = Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(server);
    server.serializeAttachment(attachment);
    if (attachment.role === "host") this.sendView(server, state);
    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws: WebSocket, raw: string | ArrayBuffer): Promise<void> {
    const state = await this.load();
    if (!state || typeof raw !== "string") return;
    let message: ClientMessage;
    try {
      message = JSON.parse(raw);
    } catch {
      return;
    }
    const attachment = ws.deserializeAttachment() as Attachment;
    const now = Date.now();

    try {
      if (attachment.role === "host" && message.type === "next") {
        advance(state, now);
      } else if (attachment.role === "pending" && message.type === "join") {
        // Rejoining with a saved token keeps the same name and score.
        const player =
          findByToken(state, message.token) ??
          addPlayer(state, message.name, { id: crypto.randomUUID(), token: crypto.randomUUID() });
        ws.serializeAttachment({ role: "player", playerId: player.id } satisfies Attachment);
        ws.send(JSON.stringify({ type: "joined", token: player.token, name: player.name }));
      } else if (attachment.role === "player" && message.type === "answer") {
        submitAnswer(state, attachment.playerId, message.choice, now);
        if (everyoneAnswered(state, this.connectedPlayerIds())) closeQuestion(state);
      } else {
        return;
      }
    } catch (error) {
      if (error instanceof GameError) {
        ws.send(JSON.stringify({ type: "error", code: error.code, message: error.message }));
        return;
      }
      throw error;
    }

    await this.save();
    await this.syncTimer(state);
    this.broadcast(state);
  }

  async webSocketClose(ws: WebSocket, code: number): Promise<void> {
    ws.close(code, "closing");
    const state = await this.load();
    // The host sees who's still connected.
    if (state) this.broadcast(state);
  }

  /** Fires when the question's time is up. */
  async alarm(): Promise<void> {
    const state = await this.load();
    if (!state || state.phase !== "question") return;
    closeQuestion(state);
    await this.save();
    this.broadcast(state);
  }

  // --- helpers -----------------------------------------------------------

  private async load(): Promise<GameState | null> {
    if (this.cached === undefined) {
      this.cached = (await this.ctx.storage.get<GameState>(STATE_KEY)) ?? null;
    }
    return this.cached;
  }

  private async save(): Promise<void> {
    await this.ctx.storage.put(STATE_KEY, this.cached);
  }

  private async syncTimer(state: GameState): Promise<void> {
    if (state.phase === "question" && state.questionEndsAt !== null) {
      await this.ctx.storage.setAlarm(state.questionEndsAt);
    } else {
      await this.ctx.storage.deleteAlarm();
    }
  }

  private connectedPlayerIds(): Set<string> {
    const ids = new Set<string>();
    for (const ws of this.ctx.getWebSockets()) {
      const a = ws.deserializeAttachment() as Attachment | null;
      if (a?.role === "player") ids.add(a.playerId);
    }
    return ids;
  }

  private broadcast(state: GameState): void {
    for (const ws of this.ctx.getWebSockets()) this.sendView(ws, state);
  }

  private sendView(ws: WebSocket, state: GameState): void {
    const a = ws.deserializeAttachment() as Attachment | null;
    const now = Date.now();
    let view: unknown;
    if (a?.role === "host") view = hostView(state, now, this.connectedPlayerIds());
    else if (a?.role === "player" && state.players[a.playerId]) {
      view = playerView(state, a.playerId, now);
    } else return;
    try {
      ws.send(JSON.stringify({ type: "state", view }));
    } catch {
      // Socket already closing: it'll get a fresh snapshot if it reconnects.
    }
  }
}
