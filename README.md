# Orion Sleep Syncer

Native SwiftUI **iOS 26+** app with **Apple Liquid Glass** design that connects directly to the Orion Sleep MCP server (`https://mcp.orionsleep.com`) over Streamable HTTP + OAuth 2.1 (PKCE) and writes 30-second epoch sleep stages and overnight vitals directly to **Apple HealthKit** — with no Grok Bot intermediary.

## Getting started

1. **Clone** the repository:
   ```bash
   git clone https://github.com/jagubosim/orion-sleep-syncer.git
   cd orion-sleep-syncer
   ```
2. **Open** `OrionSleepSyncer.xcodeproj` in **Xcode 26+** (recent builds use the **iOS 26.0** deployment target; Xcode 27.x / iOS 27 SDK also works).
3. Select the **OrionSleepSyncer** scheme and a run destination:
   - **iPhone Simulator** (iOS 26+) for UI and unit tests — HealthKit writes are limited on Simulator.
   - **Physical iPhone** (iOS 26+) for full Apple Health sync and Orion OAuth (recommended).
4. **Requirements**
   - macOS with **Xcode 26+**
   - **iOS 26.0** minimum on device or Simulator
   - **Apple ID** to build; **Apple Developer Program** membership on your team when you need device signing and the **HealthKit** entitlement on a real device
   - An **Orion Sleep** account (the app syncs live data only — no bundled demo nights)
5. **Apple Health** — on a physical device, grant read/update access when prompted (`NSHealthShareUsageDescription` / `NSHealthUpdateUsageDescription` in `Info.plist`).
6. **Orion Sleep** — open the **Sync & MCP** tab, tap **Connect Orion Sleep (OAuth 2.1)**, and sign in. Tokens are stored in the iOS Keychain. Daily sync runs after connect; use **Range Sync** to backfill a date range.
7. **Signing (optional)** — if Xcode shows signing errors, set **OrionSleepSyncer → Signing & Capabilities → Team** to your Apple Developer team (you may change `PRODUCT_BUNDLE_IDENTIFIER` if needed). The checked-in `project.yml` leaves `DEVELOPMENT_TEAM` empty; if your `project.pbxproj` still references a team ID, replace it with your own or regenerate via `xcodegen generate`.

After the first successful sync, explore **Overview**, **History & Window**, and **Sync & MCP → Raw JSON & MCP** for diagnostics.

## Highlights

- **Direct Orion Sleep MCP + OAuth 2.1 (PKCE `S256`):**
  - Automatic RFC 9728 (`/.well-known/oauth-protected-resource`) and RFC 8414 (`/.well-known/oauth-authorization-server`) metadata discovery.
  - RFC 7591 Dynamic Client Registration (`https://auth.orionsleep.com/oauth/register`) with Keychain persistence and optional manual Client ID / Bearer token overrides in **Sync & MCP → Advanced OAuth Settings**.
  - Streamable HTTP JSON-RPC 2.0 (`2025-03-26`) supporting both `application/json` and `text/event-stream` (SSE) responses with `Mcp-Session-Id` tracking (`initialize` → `notifications/initialized` → `tools/list` → `tools/call` for `get_insights` with `granularity=day`, `include_all_sessions=true`, and 31-day pages).
- **Direct-to-Apple HealthKit Mapping & Deduplication:**
  - Maps Orion Sleep 30-second epoch stages to `HKCategoryValueSleepAnalysis` (`.awake`, `.asleepREM`, `.asleepCore`, `.asleepDeep`, `.inBed`) with contiguous stage coalescing.
  - Writes overnight vitals (heart rate, HRV SDNN, respiratory rate, temperature, SpO₂) as `HKQuantitySample` records.
  - Stamps every sample with deterministic `HKMetadataKeySyncIdentifier`, `HKMetadataKeySyncVersion`, and `HKMetadataKeyExternalUUID` so re-syncing never duplicates Apple Health data.
- **Ongoing daily sync:**
  - On app open and via iOS background refresh (when allowed), pulls Orion nights from the **last 10 calendar days** and writes any missing samples to Apple Health.
  - Overview and History show at most the **last 10 calendar nights** in the in-app notebook (`sessions`). Use **Range Sync** to backfill Apple Health for older dates.
  - **Range Sync** fetches a wider Orion window for the chosen dates, writes Apple Health, then trims the notebook back to 10 nights for the UI. Nights already present in Apple Health are skipped; deterministic sync IDs prevent duplicates.
- **Apple Liquid Glass UI (iOS 26+):**
  - Built with native `.glassEffect`, `GlassEffectContainer`, `.buttonStyle(.glass)` / `.glassProminent`, floating Liquid Glass tab bar, and interactive Swift Charts 30-second epoch hypnogram.
  - Starts empty and syncs only live Orion Sleep nights after you connect.

## Opening & Running in Xcode

1. Open `OrionSleepSyncer.xcodeproj` in **Xcode 26+** (tested with Xcode 27.2 / iOS 27.2 SDK, deployment target `iOS 26.0`).
2. Select the `OrionSleepSyncer` scheme and choose an iOS 26+ Simulator or physical iPhone.
3. For running on a physical iPhone with Apple HealthKit:
   - Open target **OrionSleepSyncer → Signing & Capabilities**.
   - Select your Apple Developer Team (and customize `PRODUCT_BUNDLE_IDENTIFIER` if needed).
   - Verify the **HealthKit** capability (`com.apple.developer.healthkit`) is enabled — `OrionSleepSyncer.entitlements` and `Info.plist` (`NSHealthShareUsageDescription`, `NSHealthUpdateUsageDescription`) are already configured.
4. Build & run (`Cmd + R`), or run all 17 unit tests (`Cmd + U`).

*(If you edit `project.yml`, regenerate the Xcode project with `xcodegen generate`.)*

## Connecting Live Orion Sleep (`https://mcp.orionsleep.com`)

1. Open the **Sync & MCP** tab.
2. Tap **Connect Orion Sleep (OAuth 2.1)** to authenticate via `ASWebAuthenticationSession` at `https://app.orionsleep.com/oauth/authorize` (`scope=orion:mcp`, `resource=https://mcp.orionsleep.com`). The app registers an RFC 8252 loopback redirect `http://127.0.0.1:<port>/oauth/callback` because Orion DCR rejects custom URL schemes.
3. After sign-in, daily sync checks the last 10 calendar days for new nights to write. The app notebook holds only those recent nights; use **Range Sync** to backfill Apple Health for older dates.
4. Inspect live responses and wire transcripts anytime in **Sync & MCP → Raw JSON & MCP**.
5. If Orion's DCR endpoint requires a pre-registered `client_id` or temporary Bearer token, expand **Advanced OAuth Settings** to supply them.
