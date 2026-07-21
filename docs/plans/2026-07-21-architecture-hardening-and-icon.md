# Architecture Hardening and Icon Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Eliminate identified data-loss, injection, cache-collision, cancellation, and malformed-container risks while replacing the generic app icon with a polished Live Photo importer identity.

**Architecture:** Keep the existing SwiftUI/MVVM/service layout, but move unsafe string and local-path decisions into a small deterministic utility layer. Make the import pipeline main-actor owned, perform blocking ADB transfers away from the UI actor, and change static-to-Live upgrades into an import-first operation so failures preserve the original asset.

**Tech Stack:** Swift 6, SwiftUI, Observation, PhotoKit, AVFoundation, CryptoKit, XCTest, macOS iconutil.

---

### Task 1: Add deterministic safety utilities and tests

**Files:**
- Create: `Sources/Utilities/SafePath.swift`
- Create: `Tests/OPPOLivePhotoImporterTests/SafePathTests.swift`
- Modify: `Package.swift`

**Step 1:** Add failing tests for POSIX single-quote escaping, unique cache names for identical basenames, and safe output component generation.

**Step 2:** Run `swift test` with module caches redirected into the workspace and verify the tests fail before the utility exists.

**Step 3:** Implement minimal deterministic helpers using SHA-256 path fingerprints.

**Step 4:** Run the focused tests and verify they pass.

### Task 2: Harden ADB discovery and transfer boundaries

**Files:**
- Modify: `Sources/Services/PhotoDiscoveryService.swift`
- Modify: `Sources/Services/PhotoTransferService.swift`

**Step 1:** Quote every device-side path before embedding it in a shell command.

**Step 2:** Replace basename-only cache destinations with path-keyed local filenames and validate cached sizes against phone metadata where available.

**Step 3:** Parse `md5sum` output without breaking paths containing spaces and move blocking single-file pulls off the UI actor.

**Step 4:** Run tests and compile the app.

### Task 3: Make the import pipeline loss-resistant

**Files:**
- Modify: `Sources/ViewModels/ImportViewModel.swift`
- Modify: `Sources/Services/PhotosLibraryImportService.swift`
- Modify: `Sources/Services/LivePhotoConverter.swift`
- Modify: `Sources/App/RootView.swift`

**Step 1:** Import a converted Live Photo successfully before deleting the matched static asset.

**Step 2:** Pass AppleScript values through `run argv` instead of source interpolation.

**Step 3:** Validate all XMP-derived ranges before slicing data.

**Step 4:** Main-actor isolate observable import state, preserve the importing state while cancellation drains, and clean session data after completion unless debugging retention is enabled.

**Step 5:** Run tests, debug compilation, and release compilation.

### Task 4: Replace and verify the application icon

**Files:**
- Create: `Resources/AppIcon-1024.png`
- Modify: `Resources/AppIcon.icns`

**Step 1:** Generate a polished macOS icon combining a photo frame, motion trail, and play/shutter motif in a restrained green/teal palette.

**Step 2:** Inspect the generated 1024 px source for legibility, unwanted text, and edge quality.

**Step 3:** Produce the complete `.iconset` and compile it with `iconutil`.

**Step 4:** Build the app bundle and verify `AppIcon.icns` is copied and readable at multiple sizes.

### Task 5: Document the implementation and recommendations

**Files:**
- Modify: `README.md`

**Step 1:** Document the implementation data flow and safety properties.

**Step 2:** Record remaining architectural recommendations that are useful but too broad or risky for this hardening pass.

**Step 3:** Review the diff for unrelated changes and report verified commands and residual risks.
