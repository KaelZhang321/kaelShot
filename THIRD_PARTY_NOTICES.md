# Third-Party Notices

This document reproduces licenses and attribution notices for open-source software
integrated into or adapted by **kaelShot**.

---

## 1. Capso

**kaelShot** is built upon the modular Swift 6 + SwiftUI/AppKit architecture and 12 SPM
packages (`SharedKit`, `CaptureKit`, `AnnotationKit`, `OCRKit`, `TranslationKit`,
`RecordingKit`, `CameraKit`, `EditorKit`, `EffectsKit`, `ExportKit`, `HistoryKit`,
`ShareKit`) from [Capso](https://github.com/lzhgus/Capso).

Capso is licensed under the MIT License:

```
MIT License

Copyright (c) 2026 lzhgus

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

Source: https://github.com/lzhgus/Capso

---

## 2. ScrollSnap

Scrolling capture alignment verification, multi-column pixel-overlap offset estimation,
upward-scroll backtracking tracking, terminal frame capture, and recently-appended boundary
refresh in:

- `Packages/CaptureKit/Sources/CaptureKit/Scrolling/ScrollOffsetEstimator.swift`
- `Packages/CaptureKit/Sources/CaptureKit/Scrolling/ScrollStitcher.swift`
- `Packages/CaptureKit/Sources/CaptureKit/Scrolling/ScrollCaptureController.swift`
- `Packages/CaptureKit/Tests/CaptureKitTests/ScrollSnapOffsetEstimatorTests.swift`

are adapted from [ScrollSnap](https://github.com/Brkgng/ScrollSnap) (`StitchingManager.swift`,
`ScrollingCaptureSession.swift`, and `StitchingManagerTests.swift`).

ScrollSnap is licensed under the MIT License:

```
MIT License

Copyright (c) 2025 Berker Gungor

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

Source: https://github.com/Brkgng/ScrollSnap

---

## 3. KeyboardShortcuts

Customizable global keyboard shortcuts are powered by
[KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) (Swift Package).

KeyboardShortcuts is licensed under the MIT License:

```
MIT License

Copyright (c) Sindre Sorhus <sindresorhus@gmail.com> (https://sindresorhus.com)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

Source: https://github.com/sindresorhus/KeyboardShortcuts

---

## 4. Defaults

Type-safe UserDefaults persistence is powered by
[Defaults](https://github.com/sindresorhus/Defaults) (Swift Package).

Defaults is licensed under the MIT License (Copyright (c) Sindre Sorhus).
Source: https://github.com/sindresorhus/Defaults

---

## 5. LaunchAtLogin-Modern

Login item management is powered by
[LaunchAtLogin-Modern](https://github.com/sindresorhus/LaunchAtLogin-Modern) (Swift Package).

LaunchAtLogin-Modern is licensed under the MIT License (Copyright (c) Sindre Sorhus).
Source: https://github.com/sindresorhus/LaunchAtLogin-Modern

---

## 6. GRDB.swift

SQLite persistence in `HistoryKit` is powered by
[GRDB.swift](https://github.com/groue/GRDB.swift) (Swift Package).

GRDB.swift is licensed under the MIT License (Copyright (c) 2015-2025 Gwendal Roué).
Source: https://github.com/groue/GRDB.swift

---

## 7. KeyCastr

Portions of keystroke visualization (label transform rules and special-key glyph table in
`Packages/EffectsKit/Sources/EffectsKit/KeystrokeFormatter.swift`, and the listen-only
event-tap approach used by `KeyPressMonitor`) are adapted from
[KeyCastr](https://github.com/keycastr/keycastr).

KeyCastr is licensed under the BSD 3-Clause License:

```
Copyright (c) 2009 Stephen Deken.
Copyright (c) 2017-2024 Andrew Kitchen.
All rights reserved.

Redistribution and use in source and binary forms, with or without modification,
are permitted provided that the following conditions are met:

 * Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.
 * Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.
 * Neither the name KeyCastr nor the names of its contributors may be used to
   endorse or promote products derived from this software without specific
   prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED.
IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT,
INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING,
BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF
LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE
OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF
ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

Source: https://github.com/keycastr/keycastr/blob/main/LICENSE.md
