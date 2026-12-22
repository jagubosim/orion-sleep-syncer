# Orion Sleep Syncer

Native SwiftUI **iOS 26+** app with **Apple Liquid Glass** design that connects directly to the Orion Sleep MCP server (`https://mcp.orionsleep.com`) over Streamable HTTP + OAuth 2.1 (PKCE) and writes 30-second epoch sleep stages and overnight vitals directly to **Apple HealthKit** — with no Grok Bot intermediary.

## Highlights

- **Direct Orion Sleep MCP + OAuth 2.1 (PKCE `S256`):**
  - Automatic RFC 9728 (`/.well-known/oauth-protected-resource`) and RFC 8414 (`/.well-known/oauth-authorization-server`) metadata discovery.
  - RFC 7591 Dynamic Client Registration (`https://auth.orionsleep.com/oauth/register`) with Keychain persistence and optional manual Client ID / Bearer token overrides in **Sync & MCP → Advanced OAuth Settings**.
  - Streamable HTTP JSON-RPC 2.0 (`2025-03-26`) supporting both `application/json` and `text/event-stream` (SSE) responses with `Mcp-Session-Id` tracking (`initialize` → `notifications/initialized` → `tools/list` → `tools/call` for `get_insights`).
- **Direct-to-Apple HealthKit Mapping & Deduplication:**
  - Maps Orion Sleep 30-second epoch stages to `HKCategoryValueSleepAnalysis` (`.awake`, `.asleepREM`, `.asleepCore`, `.asleepDeep`, `.inBed`) with contiguous stage coalescing.
  - Writes overnight vitals (heart rate, HRV SDNN, respiratory rate, temperature, SpO₂) as `HKQuantitySample` records.
  - Stamps every sample with deterministic `HKMetadataKeySyncIdentifier`, `HKMetadataKeySyncVersion`, and `HKMetadataKeyExternalUUID` so re-syncing never duplicates Apple Health data.
- **30-Night Return Window Tracker:**
  - Defaults to **Dec 22, 2026 → Jan 21, 2027** (configurable in **Sync & MCP**) with nights remaining, sync coverage, bedtime consistency, sleep trend, and readiness verdict.
- **Apple Liquid Glass UI (iOS 26+) & Demo Mode:**
  - Built with native `.glassEffect`, `GlassEffectContainer`, `.buttonStyle(.glass)` / `.glassProminent`, floating Liquid Glass tab bar, and interactive Swift Charts 30-second epoch hypnogram.
  - Ships with **Demo Mode** preloaded with 6 realistic nights centered on Dec 22, 2026 for immediate simulator testing before signing into a live Orion Sleep account.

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
2. Toggle off **Demo Mode (Preloaded Dec 22 Data)**.
3. Tap **Connect Orion Sleep (OAuth 2.1)** to authenticate via `ASWebAuthenticationSession` at `https://app.orionsleep.com/oauth/authorize` (`scope=orion:mcp`, `resource=https://mcp.orionsleep.com`, callback scheme `orionsleepsyncer://oauth/callback`).
4. Inspect live responses and wire transcripts anytime in **Sync & MCP → Raw JSON & MCP**.
5. If Orion's DCR endpoint requires a pre-registered `client_id` or temporary Bearer token for your redirect URI, expand **Advanced OAuth Settings** to supply them.
