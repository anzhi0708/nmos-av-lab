# NMOS API Reference (as implemented)

Base APIs:
- IS-04 v1.3 Node API: `http://<ip>:<port>/x-nmos/node/v1.3/`
- IS-05 v1.1 Connection API: `http://<ip>:<port>/x-nmos/connection/v1.1/`
- IS-04 v1.3 Registration API client: `http://<registry>:<port>/x-nmos/registration/v1.3/`

Ports: Studio 8890, Display 8889 (both configurable; bind 0.0.0.0).

## IS-04 Node API (served)

| Method | Path | Response |
| --- | --- | --- |
| GET | `/` | `["x-nmos/"]` |
| GET | `/x-nmos/` | `["node/", "connection/"]` |
| GET | `/x-nmos/node/` | `["v1.3/"]` |
| GET | `/x-nmos/node/v1.3/` | `["self/","devices/","sources/","flows/","senders/","receivers/"]` |
| GET | `/x-nmos/node/v1.3/self/` | Node resource |
| GET | `/x-nmos/node/v1.3/devices/` and `/devices/{id}/` | Device collection / resource |
| GET | `/x-nmos/node/v1.3/sources/` and `/sources/{id}/` | Source collection / resource |
| GET | `/x-nmos/node/v1.3/flows/` and `/flows/{id}/` | Flow collection / resource |
| GET | `/x-nmos/node/v1.3/senders/` and `/senders/{id}/` | Sender collection / resource |
| GET | `/x-nmos/node/v1.3/receivers/` and `/receivers/{id}/` | Receiver collection / resource |

Resources conform to the official IS-04 schemas copied under `docs/schemas/`:
- Common fields: `id` (UUID), `version` (`<sec>:<ns>` TAI-like), `label`, `description`, `tags`.
- Node: `href`, `hostname`, `caps`, `api{versions,endpoints}`, `services`, `clocks`, `interfaces`.
- Device: `type` (`urn:x-nmos:device:generic`), `node_id`, `senders`, `receivers`, `controls` (`urn:x-nmos:control:sr-ctrl/v1.1`).
- Source: `format` (`urn:x-nmos:format:video`), `caps`, `device_id`, `parents`, `clock_name`, `grain_rate`.
- Flow (video coded): `source_id`, `device_id`, `parents`, `grain_rate`, `frame_width`, `frame_height`, `interlace_mode`, `colorspace`, `transfer_characteristic`, `media_type` (`video/H264`).
- Sender: `flow_id`, `transport` (`urn:x-nmos:transport:rtp.mcast` or `.ucast`), `device_id`, `manifest_href`, `interface_bindings`, `subscription{receiver_id,active}`, `caps`.
- Receiver: `device_id`, `transport` (`urn:x-nmos:transport:rtp`), `format`, `caps{media_types:["video/H264"]}`, `interface_bindings`, `subscription{sender_id,active}`.

## IS-04 Registration API client

| Method | Path | Purpose |
| --- | --- | --- |
| POST | `/resource` `{type, data}` | Register/update Node, Device, Source, Flow, Sender, Receiver |
| POST | `/health/nodes/{nodeId}` | Heartbeat every 5 s (configurable) |
| DELETE | `/resource/nodes/{nodeId}` | Graceful unregister (Registry cascades) |
| DELETE | `/resource/{type}/{id}` | Remove dynamic Sender/Receiver resources |
| GET | Query API `.../query/v1.3/...` | Directory queries used by Routing Matrix |

Registration order: node -> device -> sources -> flows -> senders -> receivers. If node POST returns 200 (already registered), the node is deleted and re-registered so advertised endpoints update. Duplicate resources are prevented by persistent UUIDs.

## IS-05 Connection API (served)

Common:
- GET `/x-nmos/connection/` -> `["v1.1/"]`
- GET `/x-nmos/connection/v1.1/` -> `["single/","bulk/"]`
- GET `/x-nmos/connection/v1.1/single/` and `.../bulk/` -> `["senders/","receivers/"]`

### Sender

| Method | Path | Notes |
| --- | --- | --- |
| GET | `/single/senders/` | `["{id}/", ...]` |
| GET | `/single/senders/{id}/` | `["constraints/","staged/","active/","transportfile/","transporttype/"]` |
| GET | `.../{id}/constraints/` | enum source_ip, ranges ports, rtp_enabled |
| GET | `.../{id}/staged/` | staged config, activation reset to null |
| GET | `.../{id}/active/` | active config with activation_time |
| GET | `.../{id}/transporttype/` | `urn:x-nmos:transport:rtp` |
| GET | `.../{id}/transportfile/` | `application/sdp` when active, else 404 |
| PATCH | `.../{id}/staged/` | fields `receiver_id`, `master_enable`, `activation`, `transport_params` |

Sender transport params: `source_ip`, `destination_ip`, `source_port`, `destination_port`, `rtp_enabled` (1 leg). `auto` resolves from constraints (local interface IP, default multicast group, default ports). Multicast senders require multicast `destination_ip`; unicast senders reject multicast destinations. Conflict with another active sender on the same destination is rejected.

### Receiver

| Method | Path | Notes |
| --- | --- | --- |
| GET | `/single/receivers/` | `["{id}/", ...]` |
| GET | `/single/receivers/{id}/` | `["constraints/","staged/","active/","transporttype/"]` |
| GET | `.../{id}/constraints/` | interface_ip enum, port ranges |
| GET | `.../{id}/staged/` | staged config |
| GET | `.../{id}/active/` | active config |
| GET | `.../{id}/transporttype/` | `urn:x-nmos:transport:rtp` |
| PATCH | `.../{id}/staged/` | fields `sender_id`, `master_enable`, `activation`, `transport_file`, `transport_params` |

Receiver transport params: `source_ip`, `multicast_ip`, `interface_ip`, `destination_port`, `rtp_enabled` (1 leg).

Rules enforced:
- `activation.mode`: `activate_immediate` or `null` (stage only). Scheduled modes return 501 and are not faked.
- `transport_file` must be `{data,type}` both strings with type `application/sdp` or both null; SDP must be exactly one H.264/90000 RTP/AVP video leg with c= line.
- SDP fills `multicast_ip` (when c= is multicast), `source_ip` (a=source-filter), `destination_port`, `rtp_enabled=true`. Explicit `transport_params` in the same PATCH override SDP-derived values.
- Enabling a Receiver (`master_enable=true`) without a transport file is rejected (400).
- Riedel unicast compatibility: if `multicast_ip` equals this receiver's own interface IP it is normalized to `null` with a diagnostic log; any other non-multicast value is rejected (400).
- On activation the Receiver resource `subscription` is updated and re-registered; media activation failure returns 500 and does not leave active state changed.
- `interface_ip: "auto"` resolves to the local interface IP; `destination_port: "auto"` resolves from SDP or the receiver default.

### Bulk

| Method | Path | Body |
| --- | --- | --- |
| POST | `/x-nmos/connection/v1.1/bulk/senders/` | `[{"id": "<uuid>", "params": {...}}, ...]` |
| POST | `/x-nmos/connection/v1.1/bulk/receivers/` | same |

Response: HTTP 200 with per-item `{id, code}` or `{id, code, error, debug}`. Unknown IDs produce `404` items without aborting the batch. Malformed top-level arrays return 400.

### Errors

Errors use `{"code": <http>, "error": "<message>", "debug": null}` with status 400 (validation), 404 (unknown resource), 405 (method), 500 (activation failure), 501 (unsupported activation mode).

## Registry discovery (mDNS)

Service types: `_nmos-register._tcp.local.` and legacy `_nmos-registration._tcp.local.`.

Flow: PTR -> SRV (target host, port) -> TXT (`api_ver`, `api_proto`, `api_auth`, `pri`, `api_ver`) -> A records for the SRV target.
The Registry IP is never parsed from the service instance name.
TXT filter: `api_ver` list contains `v1.3`; `api_proto` http; `api_auth` false; `pri` numeric if present.
Candidates are ordered by `pri`, then each address is HTTP-probed at `/x-nmos/registration/v1.3` (200 required) before selection. `127.0.0.1` A records are ignored. HTTPS or auth registries are not treated as usable.
