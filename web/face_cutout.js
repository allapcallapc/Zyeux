// Face outline detection for the question editor (lib/services/face_cutout.dart).
//
// Uses Google's MediaPipe Face Landmarker, run entirely in the browser: the
// photo never leaves the device for this. The library (~1 MB) and the model
// (~4 MB) are only downloaded the first time a face photo is processed.
//
// window.zyeuxFaceOutline(bytes) -> Promise<number[] | null>
//   bytes: the photo (Uint8Array, JPEG/PNG)
//   result: [x0, y0, x1, y1, ...] in fractions of the photo's width/height:
//   the face outline (36 points: forehead -> right cheek -> chin -> left
//   cheek), then the tip of the nose, then the top of the upper lip, then
//   the corners of the eyes (image left to right: outer, inner, inner,
//   outer) to place the eye box. Null when no face is found (a dog, a back
//   of a head...).
(function () {
  const VERSION = '1.3.0';
  const BASE = `https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@${VERSION}`;
  const MODEL =
    'https://storage.googleapis.com/mediapipe-models/face_landmarker/face_landmarker/float16/1/face_landmarker.task';
  // MediaPipe's FACE_OVAL landmark indices, in order around the face.
  const OVAL = [
    10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377, 152, 148, 176,
    149, 150, 136, 172, 58, 132, 93, 234, 127, 162, 21, 54, 103, 67, 109,
  ];

  let landmarker = null;

  async function getLandmarker() {
    if (!landmarker) {
      landmarker = (async () => {
        const vision = await import(`${BASE}/vision_bundle.mjs`);
        const fileset = await vision.FilesetResolver.forVisionTasks(`${BASE}/wasm`);
        return vision.FaceLandmarker.createFromOptions(fileset, {
          baseOptions: { modelAssetPath: MODEL, delegate: 'CPU' },
          runningMode: 'IMAGE',
          numFaces: 1,
        });
      })();
      // Let a failed download be retried next time.
      landmarker.catch(() => (landmarker = null));
    }
    return landmarker;
  }

  window.zyeuxFaceOutline = async function (bytes) {
    const detector = await getLandmarker();
    const bitmap = await createImageBitmap(new Blob([bytes]));
    try {
      const result = detector.detect(bitmap);
      const points = result && result.faceLandmarks && result.faceLandmarks[0];
      if (!points) return null;
      // 1 = tip of the nose, 0 = top of the upper lip; 33/133 and 362/263 =
      // the corners of the eye on the photo's left, then on its right.
      return [...OVAL, 1, 0, 33, 133, 362, 263].flatMap((i) => [points[i].x, points[i].y]);
    } finally {
      bitmap.close();
    }
  };
})();
