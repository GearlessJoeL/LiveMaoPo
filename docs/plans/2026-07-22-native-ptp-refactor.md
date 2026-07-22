# Native PTP Architecture Refactor

**Goal:** Replace the ADB architecture completely with macOS ImageCaptureCore/PTP so the app works without Android developer mode or USB debugging.

## Design

- Discover USB photo devices through `ICDeviceBrowser` push notifications.
- Own one persistent `ICCameraDevice` session for each physical connection; never close and reopen it during normal use because PLG110 can stall on a second PTP `GetDeviceInfo` request.
- Expose scan, preview and download through a single transport service consumed by view models.
- Build the media catalog incrementally and surface its progress while ImageCaptureCore enumerates the phone.
- Match Android camera-directory preferences against the PTP folder hierarchy.
- Request native thumbnails first. For image fallback, read only the leading bytes and extract embedded JPEG previews. For video fallback, read a small head/tail sparse MP4 and generate the first frame locally.
- Download selected originals directly into the import session directory.
- Remove ADB discovery, commands, bundled binary, custom-path settings and USB-debugging guidance.

## Verification

- Unit-test PTP path matching and media filtering.
- Run the existing safety test suite.
- Compile and link the app with ImageCaptureCore.
- Smoke-test PLG110 detection, persistent connection state, catalog scan, photo preview, video preview and selected-file download.
- Build the final `.app`, inspect its bundle/resources/signature, then commit the PTP refactor.

