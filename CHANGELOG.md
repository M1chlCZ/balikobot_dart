## Unreleased

- Added `downloadLabelTo` and `downloadBatchLabelsTo`, which stream a label
  body into an `IOSink` and return a `LabelDownload` with the file name and the
  declared media type. The label host allowlist and the magic prefix check run
  before the first byte, the fixed 4 MiB label limit is enforced while the body
  arrives, and a sink failure is propagated unchanged.
- `downloadLabel` and `downloadBatchLabels` keep their signatures and behavior.

## 0.4.1

- The README and the branch path helper document that `ZIPCODES` is not
  implemented. Balíkobot retires the method for all carriers on 2027-02-01;
  branch and postal-code data continues to come from `BRANCHES`.

## [0.4.0] - 2026-12-01

- `Carrier.dsv` for the `/dsv/*` URL set that replaces `/dbschenker/*` on
  2027-09-18. `Carrier.dbschenker` is a deprecated alias, and
  `Carrier.fromString('dbschenker')` normalizes to `dsv`.
- `resolveBranchId` returns the stored branch ID for Česká pošta service `10`;
  the other Česká pošta services and Slovenská pošta keep the branch ZIP.
- README notes for the Pošta bez hranic offer from 2027-01-01.

## [0.3.1] - 2026-11-16

- `addPackage` reports a matching package's `carrier_error` as
  `BalikobotCarrierOutageException`, including in HTTP error responses. Its
  code is `BalikobotError.ambiguous`, so reconcile with `overview` before
  another attempt.
- `overview` requires an explicit package array. A missing or null array
  throws `BalikobotError.invalidResponse` instead of returning an empty list.

## [0.3.0] - 2026-11-14

- Added `downloadLabelPdf`: looks up and downloads one label and requires a
  PDF body. Other media types throw `BalikobotError.invalidResponse`.
- Added `trackStatusStream`: polls `trackStatus` and emits each changed
  status until `stopWhen` returns true, a poll fails, or the subscription is
  cancelled.
- Cache `carrierCapabilities` results for `Config.capabilityCacheTtl`
  (ten minutes by default, zero disables). Add `refresh` and
  `clearCapabilityCache()`.

## [0.2.0] - 2026-10-13

- Added `downloadBatchLabels`: requests and downloads the labels of one to
  1000 packages in one call. A single package returns a PDF or ZPL body and
  several packages return a ZIP archive; the method returns the raw body with
  the validated media type.
- Added `parseTrackingNotifications` and the `TrackingNotification` model: parse
  the JSON body of a tracking webhook into typed notifications.

## 0.1.1

- Documentation and internal cleanup.

## 0.1.0

- Initial release: a parity port of balikobot-go v0.2.0.
- Six sentinel errors in `BalikobotError` with a `retryAfter` hint.
- Typed `Carrier`, `Currency`, and `Country` codes with `fromString` and
  `isValid`.
- Account mode with the `liveAccount` check and the five-minute cache.
- Hard response limits, refused redirects, and the label host allowlist.
- Built on `json_rest_client` and `http`.
