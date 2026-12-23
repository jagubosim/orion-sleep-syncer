# Orion Sleep Syncer

Native SwiftUI **iOS 26+** app with **Apple Liquid Glass** design that connects directly to the Orion Sleep MCP server (`https://mcp.orionsleep.com`) over Streamable HTTP + OAuth 2.1 (PKCE) and writes 30-second epoch sleep stages and overnight vitals directly to **Apple HealthKit** — with no Grok Bot intermediary.

## Highlights

- **Direct Orion Sleep MCP + OAuth 2.1 (PKCE `S256`):**
  - Automatic RFC 9728 (`/.well-known/oauth-protected-resource`) and RFC 8414 (`/.well-known/oauth-authorization-server`) metadata discovery.
  - RFC 7591 Dynamic Client Registration (`https://auth.orionsleep.com/oauth/register`) with Keychain persistence and optional manual Client ID / Bearer token overrides in **Sync & MCP → Advanced OAuth Settings**.
  - Streamable HTTP JSON-RPC 2.0 (`2025-03-26`) supporting both `application/json` and `text/event-stream` (SSE) responses with `Mcp-Session-Id` tracking (`initialize` → `notifications/initialized` → `tools/list` → `tools/call` for `get_insights` with `granularity=day`, `include_all_sessions=true`, and 31-day pages).
- **Direct-to-Apple HealthKit Mapping & Deduplication:**
  - Maps Orion Sleep 30-second epoch stages to `HKCategoryValueSleepAnalysis` (`.awake`, `.asleepREM`, `.asleepCore`, `.asleepDeep`, `.inBed`) with contiguous stage coalescing.
  - Writes overnight vitals (heart rate, HRV SDNN, respiratory rate, temperature, SpO₂) as `HKQuantitySample` records.
  - Stamps every sample with deterministic `HKMetadataKeySyncIdentifier`, `HKMetadataKeySyncVersion`, and `HKMetadataKeyExternalUUID` so re-syncing never duplicates Apple Health data.
- **Ongoing daily sync (no cutoff date):**
  - Pulls the latest Orion sessions and writes new nights to Apple Health every day, including when the app opens and via iOS background refresh when allowed.
  - **Range Sync** lets you pick a start and end date to backfill or recheck a period. Nights already present in Apple Health are skipped; deterministic sync IDs prevent duplicates.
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
3. After sign-in, daily sync keeps writing new nights indefinitely. Use **Range Sync** to backfill or recheck a date range.
4. Inspect live responses and wire transcripts anytime in **Sync & MCP → Raw JSON & MCP**.
5. If Orion's DCR endpoint requires a pre-registered `client_id` or temporary Bearer token, expand **Advanced OAuth Settings** to supply them.
