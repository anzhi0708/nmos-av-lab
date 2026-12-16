# Third-party dependencies and licenses

Dependencies are resolved from pub.dev and pinned in each `pubspec.yaml`/`pubspec.lock`. Licenses below are as declared by the upstream packages; review the license files in the pub cache for full texts.

## Dart / Flutter packages (direct)

| Package | Version | Used by | License |
| --- | --- | --- | --- |
| flutter_riverpod | 3.5.0 | apps | MIT |
| http | 1.7.0 | apps, nmos_core, nmos_network | BSD-3-Clause |
| shelf | 1.4.3 | nmos_core | BSD-3-Clause |
| shelf_router | 1.1.5 | apps | BSD-3-Clause |
| multicast_dns | 0.3.3+1 | apps, nmos_network | BSD-3-Clause |
| uuid | 4.7.0 | apps, nmos_core | MIT |
| media_kit | 1.2.6 | apps, nmos_media | MIT |
| media_kit_video | 2.0.1 | apps, nmos_media | MIT |
| media_kit_libs_video | 1.0.7 | apps | MIT |
| shared_preferences | 2.5.6 | apps | BSD-3-Clause |
| path_provider | 2.1.6 | apps | BSD-3-Clause |
| logging | 1.3.0 | apps, nmos_core, nmos_network, nmos_media | BSD-3-Clause |
| connectivity_plus | 7.3.2 | apps | BSD-3-Clause |
| file_picker | 13.6.3 | apps/studio | MIT |
| window_manager | 0.7.2 | apps/studio | MIT |
| fl_chart | 1.3.2 | apps/studio | MIT |
| flutter_lints / lints | 6.0.0 | dev | BSD-3-Clause |

## Native media components

- **nmos-cpp Registry** from https://github.com/sony/nmos-cpp is included as a standalone executable in the Windows portable package. See licenses/nmos-cpp-LICENSE.txt (Apache 2.0) and licenses/nmos-cpp-build.txt for the Conan build dependencies.

- **FFmpeg** runs as a separate process. Windows portable builds include the static Gyan executable, its GPLv3 text and build information with upstream source link in the licenses folder. Development builds can use PATH.
- **Microsoft Visual C++** runtime DLLs come from the Visual Studio x64 release CRT redistributable directory. Flutter package notices are in data/flutter_assets/NOTICES.Z.
- **libmpv / mpv** — bundled for Android via `media_kit_libs_android_video` (libmpv build from `media-kit/libmpv-android-video-build`, v1.1.7) and for Windows desktop via `media_kit_libs_windows_video`. mpv/libmpv are LGPLv2.1+ (or GPL with certain build options); see the upstream `mpv` and `libmpv-android-video-build` license terms.
- **media_kit** native libraries are pulled in transitively: `media_kit_libs_android_video` 1.3.8, `media_kit_libs_windows_video` 1.0.11, `media_kit_libs_linux` 1.2.1.

## Android SDK components downloaded by Gradle

- Android NDK 28.2.13676358, CMake 3.22.1, Build-Tools 36.0.0, Platform android-36 — Android SDK licenses apply.

## Reference scripts

- `reference/nmos_sender_v2.py`, `reference/nmos_termux_play_v2.py` — prior project code, behavioral reference only; not part of the runtime build.

## Notes

- `docs/schemas/*.json` are official AMWA NMOS IS-04/IS-05 schemas used as specification reference (AMWA specifications are freely available; see specs.amwa.tv).
- This project does not claim SMPTE ST 2110 or IPMX compliance for generic H.264 RTP streams.
