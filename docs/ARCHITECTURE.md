# Architecture

## Principles

- Protocol logic never imports Flutter widgets: `nmos_core` and `nmos_network` are pure Dart; `nmos_media` depends on `media_kit` only for the player wrapper.
- Typed models and explicit state: staged configuration, active configuration and playback state are three distinct layers.
- Deterministic cleanup: FFmpeg processes, libmpv instances, UDP sockets, multicast memberships and temp SDP files are released on stop/disconnect/exit.

## Layers

```
+--------------------------------------------------------------+
| apps/studio (Windows/Linux)      apps/display (Android)      |
|  StudioController                  DisplayController         |
|  UI pages (Riverpod Provider)      UI pages                  |
+----------------------+---------------------------------------+
                       |
+----------------------v---------------------------------------+
| nmos_media: FfmpegSender, MediaEngine, ReceiverPlayer,       |
|              RtpRouter, RtpStatistics, SdpRewriter           |
+----------------------+---------------------------------------+
                       |
+----------------------v---------------------------------------+
| nmos_core: models, Is05Server, NmosHttpServer, SDP parser,   |
|            RegistryClient, RegistrationManager, logs, TAI    |
| nmos_network: InterfaceInspector, MdnRegistryDiscovery,      |
|               diagnostics                                    |
| nmos_platform: Android MulticastLock / keep-screen-on        |
| nmos_ui: theme + components                                  |
+--------------------------------------------------------------+
```

## Control path (NMOS)

```
Controller (Riedel / Studio Routing Matrix)
    | PATCH /x-nmos/connection/v1.1/single/{senders|receivers}/{id}/staged/
    v
NmosHttpServer (shelf) -> Is05Server
    - validates fields, activation, constraints, SDP
    - staged update or immediate activation
    - onActivate callback -> media engine / FFmpeg
    - updates IS-04 subscription -> RegistrationManager -> Registry
```

Registration uses persistent UUIDs (`IdentityStore`: `shared_preferences` on both apps) so restarts and network changes never create duplicate devices. Resource versions come from a monotonic TAI-like clock (`TaiVersionClock`, UTC + 37 s approximation, not PTP).

## Address model

| Address | Meaning |
| --- | --- |
| Bind Address | HTTP servers listen on `0.0.0.0` (port 8890 Studio / 8889 Display, configurable) |
| Advertised Address | interface IPv4 advertised in Node API endpoints and hrefs |
| Registry Address | selected Registration API base URL |
| Media Interface | interface IP bound for RTP / multicast joins |
| Multicast Address | destination group from Sender config or Receiver SDP |

The active interface stays in use while its name and address remain available. Connectivity notifications and an 8 s poll detect removal or DHCP renewal. After a 1.5 s confirmation the apps prefer a new address on the same NIC, then a LAN alternative. During a DHCP gap they wait instead of falling back to an Android cellular interface or a host-only adapter. Explicit selection is retained in preferences.

On handover the apps retire the old Registry client, invalidate in-flight discovery results and update the Node endpoint, Device controls, Sender manifests and Sender/Receiver interface bindings. The IS-05 layer updates local IP constraints, staged and active local addresses separately, then restarts enabled senders and receiver subscriptions. Pending edits remain staged. FFmpeg can exit before interface removal is reported. Studio retains the interrupted configuration during the check and cancels that retry on explicit activation or stop.

Discovery explicitly asks for A records of the SRV target even if an additional address was cached. It probes the returned addresses concurrently and selects a reachable candidate in preference order. A Registration POST returning 200 updates the existing resource without deleting the Node. A loopback Registry URL never determines the media interface.

## Sender path (Studio)

`SenderConfig` -> `Is05Server.patchSenderStaged` -> `FfmpegSender.start(SenderMediaConfig)`:
- argument array via `Process.start` (never a shell string),
- FFmpeg writes the SDP (`-sdp_file`) from its real RTP output; the file is read only after it exists and contains `m=video`/`a=rtpmap` and is cleared on stop,
- stderr is captured into logs; unexpected exits flip the active sender state to disabled.

## Receiver path (Studio / Display)

```
IS-05 activation (SDP + effective params)
   -> MediaEngine.activateReceiver
       -> RtpRouter.subscribe(key)   (shared socket, refcounted)
           - multicast: join group on chosen interface (or default)
           - unicast: bind destination port
           - H264TransportStream per receiver, separate loopback UDP port
           - depacketize single NAL, STAP-A and FU-A, drop damaged frames
           - emit MPEG-TS (H.264 unchanged, RTP clock mapped to PTS)
       -> ReceiverPlayer.playStream (direct libmpv loadfile on loopback)
       -> watchdog: missing RTP or stalled video progress => NO SIGNAL
```

- Same stream subscribed by two Receivers shares one network socket; the forwarded copies go to distinct loopback ports so both players can play simultaneously.
- `source-filter` SDP is applied at the application layer as packet filtering only (documented as not network-layer SSM).
- The local TS path carries video only. It ignores RTCP. The raw forwarding utility still separates multiplexed RTCP. Separate RTCP sockets and feedback are not implemented.
- The Windows libmpv bundled with this build reports "Unknown lavf format sdp". The local TS path avoids dependence on SDP demux support on both platforms. The native loadfile command uses an internally constructed loopback URL because mpv rejects UDP URLs in plaintext playlists. No global unsafe-playlist setting is necessary.
- Playback requires nonzero video dimensions and advancing playback time. A successful PATCH or increasing packet count alone is insufficient. This is a decoder progress check, not proof that the screen is visible.
- Unicast compatibility: when a controller puts the Receiver's own IPv4 address into `multicast_ip`, `validateReceiverParams` normalizes it to `null` with a log line (only the local address is accepted; arbitrary non-multicast values are rejected).

## State separation

| State | Owner | Meaning |
| --- | --- | --- |
| staged | `SenderConnection`/`ReceiverConnection` | not yet applied configuration |
| active | same | applied connection configuration |
| playback | `MediaEngine` / `ReceiverPlayer` | actual media rendering (`idle/connecting/playing/noSignal/error`) |

HTTP 200 only reports API success; the UI derives `NO SIGNAL`, transport, and RTP statistics independently.

## Embedded HTTP servers

`shelf` + `shelf_io` serve both IS-04 Node API and IS-05 Connection API from one server per app (`NmosHttpServer`), with CORS headers and structured `{code,error,debug}` errors. Ports are configurable; if the preferred port is busy a dynamic port is chosen and advertised state is updated.

## Persistence

`shared_preferences` stores UUIDs, sender configs, receiver labels/count, port, registry mode/URL, theme, locale, signal timeout and auto-reconnect.

## Failure handling

- Registry unavailable/5xx: `NmosRegistryUnavailable` -> registration state `reconnecting`, heartbeat loop retries.
- Registry 4xx rejection: `NmosRegistrationRejected` -> state `rejected`, logged with body.
- Network interface change: periodic 8 s check + connectivity events -> re-enumerate, re-advertise, re-register, listeners re-apply on reconnect.
- Display retries player errors with a 15 s cooldown. During a signal outage the router stays subscribed. On RTP return the watchdog reopens only the loopback player once.
