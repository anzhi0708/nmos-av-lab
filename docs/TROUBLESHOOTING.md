# Troubleshooting

## Registry not discovered

- Run **Network -> Run mDNS discovery** (Studio) or **Diagnostics -> mDNS Browser** (Display). The candidate list shows PTR instance, SRV target/port, A records, TXT and HTTP probe status.
- Requirements: same subnet, UDP 5353 allowed, Wi-Fi AP does not block multicast, TXT `api_ver` includes `v1.3`, `api_proto=http`, `api_auth=false`.
- Cross-subnet unicast DNS-SD is not implemented; use **Manual** Registry mode with `http://<registry-ip>:3212`.
- Loopback A records are intentionally ignored; advertise the Registry on a real interface.

## USB tethering to phone hotspot

1. Keep Display in the foreground. Start with automatic Registry discovery and active multicast routes. Note the selected adapters, Node UUIDs and live pictures.
2. Enable the phone hotspot and connect the PC to it while USB sharing still works. Check that Wi-Fi has a valid IPv4 address. Both applications keep their current adapter while it remains present.
3. Turn off USB tethering on the phone. The USB cable can stay attached for debugging. Do not restart the apps or patch any connections.
4. Check that both advertised IPs move to Wi-Fi. Confirm the same devices reappear in the matrix and both pictures move. Verify again after the Registry expiry interval. Discovery and playback recover independently.
5. If a device remains offline, check mDNS SRV and all A answers, then HTTP reachability. A manual Registry URL containing the old IP must be updated manually. If only video fails, verify the new interface supports multicast. Explicit remote unicast destinations or source filters are preserved and may require a new controller route when the remote IP changes.

## Android shows NO SIGNAL

- `NO SIGNAL` is shown when active config is enabled but no RTP arrives within the signal timeout (default 2 s) or playback dropped. Check **Diagnostics -> RTP Monitor** and **IS-05 Inspector**.
- Ensure the Display received an IS-05 PATCH (Riedel/Studio routing) and that the SDP destination matches the Sender channel.
- On Android Wi-Fi, multicast is filtered unless `WifiManager.MulticastLock` is held; the app acquires it at startup and logs `MulticastLock held`. Connection over USB tethering or a hotspot that filters multicast: use **Unicast** (Studio Sender uncheck "Multicast sender", destination = Display IP; Display Receiver receives SDP/params via PATCH and listens on its interface).
- Verify the local interface IP shown in **Network** matches the subnet of the Sender.

## Packets arrive but the picture stays black

- Confirm the app log shows **Opening MPEG-TS** followed by **Decoded video** with nonzero dimensions. A growing RTP count alone only proves packets arrived. The historical **Opening local SDP** message indicates an older build.
- A standalone mpv executable and the libmpv distributed with Studio can have different input formats. The bundled Windows library rejected forced SDP with **Unknown lavf format sdp**. The receiver now parses the actual SDP in Dart, reconstructs H.264 access units and feeds the local player MPEG-TS over loopback. Only the local feed changes. Keep the sender and controller on RTP and SDP.
- A receiver joining mid-stream waits for an IDR. Sources need periodic IDRs and usable SPS/PPS in the stream or SDP. Use H.264/90000, packetization mode 0 or 1. Interleaved mode is unsupported. After loss the receiver skips incomplete video until a clean IDR.
- For a regression check with FFmpeg on PATH, run these commands in PowerShell from the repo root. This includes a 30-frame encode, RTP forwarding and decode test on loopback. For screen verification, route A and B separately, then both to A. Stop and restart A without re-routing and watch for actual moving pictures.

```powershell
Set-Location packages/nmos_media
$env:NMOS_TEST_FFMPEG = '1'
flutter test
```

## Studio sender does not start

- FFmpeg must be on PATH (`ffmpeg -version`). The Overview page shows the detected FFmpeg version or "not found".
- Check **Logs** for `FFMPEG` lines (stderr is captured). Typical causes: port in use, invalid destination, local video path missing.
- Sender stops unexpectedly: the active state is flipped to disabled and the error is recorded; restart from the Senders page.

## Invalid PATCH returns 400 / 501

- Scheduled activation (`activate_scheduled_absolute/relative`) is not implemented and returns 501 by design.
- Receiver activation without a valid H.264/90000 single-leg video RTP SDP returns 400.
- `multicast_ip` must be a multicast address or null; the only unicast exception is the receiver's own IP (Riedel compatibility, normalized to null with a log line).
- Non-H.264, audio, multi-media SDPs are rejected with a message.

## Windows build fails with "Unable to find suitable Visual Studio toolchain"

- Install Visual Studio 2022 with **Desktop development with C++** workload and the **C++ CMake tools for Windows** component (`Microsoft.VisualStudio.Workload.NativeDesktop` + `Microsoft.VisualStudio.Component.VC.CMake.Project`), then rerun `flutter build windows --release`.
- If VS Installer fails with `0x80004003: value cannot be null. Parameter name: root`: check that the machine environment variable `SystemDrive` is set (normally `C:`). Without it `SHGetKnownFolderPath(FOLDERID_ProgramData)` fails with `0x80070003` and the installer cannot find its root. Set it with `[Environment]::SetEnvironmentVariable('SystemDrive','C:','Machine')` (new processes need a restart to see it) and rerun the installer.
- On systems with code page 936 (Chinese locale), the `connectivity_plus` Windows plugin can trigger MSVC warning C4819 (`character cannot be represented in current code page`), which is treated as an error. Build with MSVC UTF-8 mode:

  ```powershell
  $env:SystemDrive='C:'; $env:CL='/utf-8'
  cd apps/studio; flutter build windows --release
  ```

- If `build/windows/x64/runner/Release/` only contains `studio.exe`, a stale `CMakeCache.txt` may have `CMAKE_INSTALL_PREFIX=C:/Program Files/studio`. Delete the whole `apps/studio/build/windows` directory (using an absolute path) and rebuild; do not copy build output out of `C:\Program Files`.
- Distribution requires the whole `build/windows/x64/runner/Release/` folder (app, Flutter DLL, libmpv and other DLLs), not only the `.exe`.

## Android build

- Gradle may download NDK/CMake/build-tools; Android SDK licenses must be accepted (`flutter doctor --android-licenses`).
- Output APK is `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` (prefer arm64-v8a on modern phones).
- Cleartext HTTP is enabled via `android:usesCleartextTraffic="true"` for local Registry/Node APIs.

## Viewing diagnostics

- **Studio Network -> Export Diagnostics** and **Display Diagnostics -> Export Diagnostics** write a text file containing interfaces, mDNS candidates, sender SDPs, receiver active configs, playback state and the log buffer to the app documents folder (`nmos-av-lab/`).
- Use **Logs** pages to filter/search; categories include `HTTP`, `IS-05`, `REGISTRY`, `mDNS`, `FFMPEG`, `RTP`, `ROUTING`, `NET`, `SENDER`, `RECEIVER`, `PLAYER[...]`, `DIAG`.
