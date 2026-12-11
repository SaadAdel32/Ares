# AI Coach: skeleton alignment fix

## Problem
The skeleton was drawn in the wrong place and at the wrong angle, not on the person.

## Root cause
Apple Vision was told to read each camera frame as upright and mirrored (`.leftMirrored`).
The joint positions it returns are therefore in the upright, mirrored portrait picture
shown in the preview, with the origin at the bottom-left.

The overlay passed those positions to `AVCaptureVideoPreviewLayer.layerPointConverted(fromCaptureDevicePoint:)`.
That function expects positions in the camera sensor's own frame, which is sideways
(landscape) and not mirrored. The axes were swapped, so every joint was drawn rotated 90°
and flipped relative to the body.

## Fix (`Views/Main/CameraCoachView.swift`, `Services/AresMediaPipePipeline.swift`)
- **Camera frames:** the video data connection now delivers frames rotated to portrait
  (`videoRotationAngle = 90`) and mirrored, exactly like the preview. Vision and the
  MediaPipe classifier analyse them with orientation `.up`. If a device can't rotate the
  frames, both fall back to `.leftMirrored`, which yields the same image.
- **Preview:** the preview connection is also set explicitly to portrait and mirrored.
- **Drawing:** the skeleton is placed inside the preview's actual video rectangle, taken
  from `layerRectConverted(fromMetadataOutputRect:)`, so the aspect-fit bars are accounted
  for. Joints are mapped with `x → left to right` and `y → bottom to top`, in the same
  image space Vision used.
- **Unchanged:** rep counting, angles and form checks. Joint coordinates have the same
  meaning as before.

## Check on an iPhone
1. Start the coach in portrait and stand side-on. The joints should sit on the shoulder,
   elbow, wrist, hip, knee and ankle.
2. Raise your right hand. The skeleton should rise on the same side of the screen as your
   hand in the mirrored preview.
3. Step closer and farther away. The skeleton should stay on the body, including near the
   top and bottom bars of the preview.
