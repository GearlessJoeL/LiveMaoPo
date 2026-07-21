# Video Discovery, Preview, and Import Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Include standalone phone videos in scanning, show a real MediaStore thumbnail within a 3-second budget when available, and import selected videos into Photos without downloading full videos during preview.

**Architecture:** Extend the existing `PhotoItem` pipeline with an explicit image/video media kind instead of duplicating the list and selection UI. Query Android MediaStore once per scan to map videos to provider thumbnail URIs, then fetch each small thumbnail with a 2.5-second hard timeout and cache it locally; missing or slow thumbnails keep an immediate video placeholder. Full video transfer remains deferred until import, where PhotoKit creates a `.video` asset.

**Tech Stack:** Swift 6, SwiftUI Observation, ADB `find/stat/content`, Android MediaStore, ImageIO, PhotoKit, XCTest.

---

### Task 1: Add media-kind classification

**Files:**
- Create: `Sources/SafetyCore/MediaFileKind.swift`
- Modify: `Sources/Models/PhotoItem.swift`
- Test: `Tests/OPPOLivePhotoImporterTests/MediaFileKindTests.swift`

**Steps:**
1. Write failing tests for JPEG/HEIC/PNG/DNG as images and MP4/MOV/M4V/3GP as videos, including mixed-case extensions.
2. Run `swift test --filter MediaFileKindTests` and confirm the new type is missing.
3. Implement `MediaFileKind` and add `mediaKind` plus optional provider-thumbnail URI to `PhotoItem`.
4. Run the focused tests and confirm they pass.

### Task 2: Discover standalone videos and MediaStore thumbnails

**Files:**
- Create: `Sources/SafetyCore/MediaStoreOutputParser.swift`
- Modify: `Sources/Services/PhotoDiscoveryService.swift:17-310`
- Test: `Tests/OPPOLivePhotoImporterTests/MediaStoreOutputParserTests.swift`

**Steps:**
1. Write parser tests using representative `content query` rows, missing fields, paths containing spaces, and duplicate video IDs.
2. Run the focused tests and confirm failure.
3. Extend `find` and `ls` filters to include MP4/MOV/M4V/3GP and derive each item's media kind.
4. Query `content://media/external/video/media` and `content://media/external/video/thumbnails` once, joining original `_data` paths to thumbnail row IDs.
5. Store a `content://media/external/video/thumbnails/{id}` URI on matched video items.
6. Run parser tests and the full scanner build.

### Task 3: Add bounded video-thumbnail loading

**Files:**
- Create: `Sources/Services/VideoThumbnailService.swift`
- Modify: `Sources/Services/PhotoDiscoveryService.swift:50-226`
- Modify: `Sources/ViewModels/PhotoListViewModel.swift:315-380`

**Steps:**
1. Add a cache key separate from complete-file cache entries.
2. Read the provider thumbnail through `adb exec-out content read --uri ...` with a 2.5-second timeout.
3. Validate and normalize returned image bytes with ImageIO before caching.
4. Return a successful video preview without setting `localCacheURL`; never fall back to a complete video pull during scanning.
5. Keep the existing generic placeholder if the provider has no thumbnail or misses the deadline.
6. Run the full test suite and confirm image previews remain unchanged.

### Task 4: Present videos in the existing adaptive grid

**Files:**
- Modify: `Sources/Views/Components/PhotoThumbnail.swift`
- Modify: `Sources/Views/ManagedPhotosSheet.swift`
- Modify: `Sources/App/RootView.swift`
- Modify: `Sources/ViewModels/PhotoListViewModel.swift`

**Steps:**
1. Add a video camera placeholder and a persistent `视频` badge for video items.
2. Show video count beside live-photo count and include it in confirmation text.
3. Rename user-facing totals from photo-only wording to media wording where needed.
4. Confirm wide and compact layouts compile and do not overflow.

### Task 5: Import and deduplicate videos safely

**Files:**
- Modify: `Sources/Services/PhotosLibraryImportService.swift:22-90`
- Modify: `Sources/ViewModels/ImportViewModel.swift:51-160`
- Modify: `Sources/ViewModels/PhotoListViewModel.swift:91-270`
- Modify: `Sources/Models/ImportPreferences.swift`
- Modify: `Sources/Views/SettingsView.swift`

**Steps:**
1. Add `importVideo(fileURL:)` using `PHAssetCreationRequest` with `.video`.
2. Branch before Live Photo detection so standalone videos transfer once and import directly.
3. Reuse filename/size/date duplicate matching; route ambiguous video matches through MD5 rather than Live Photo pass 2.
4. Enable standalone videos by default and expose a positive `扫描独立视频` preference.
5. Run all tests and manually verify import progress wording.

### Task 6: Verify performance and package the app

**Files:**
- Modify: `README.md`
- Modify: `docs/ARCHITECTURE_REVIEW.md`

**Steps:**
1. With the OPPO connected, measure MediaStore query and three representative video-thumbnail fetches using `/usr/bin/time -p`.
2. Confirm each fetch completes within 3 seconds; record failures as placeholders rather than triggering full pulls.
3. Run `swift test` and expect zero failures.
4. Run `make -B`, verify `codesign --verify --deep --strict`, and lint Info.plist.
5. Commit implementation and generated documentation with a focused Git message.
