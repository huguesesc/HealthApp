# Nell connected AI: security and provider roadmap

**Reviewed 2026-12-05.** Scope: source inspection of the existing iOS implementation at `31a88fde`, credential storage, AI transport, tools, relevant profile and daily-summary data, and the proposed provider connections. This is a bounded development audit, not a penetration test, legal opinion, or App Store clearance. No provider credentials or personal data were used. GitHub currently reports the repository as private with an MIT license; earlier public visibility reports are not proof of present exposure or of open-source partner eligibility.

## 1. Product decision

- Free offline health, training, food, and cycle features. No in-app payments, commercial credit ledger, or subscription in this phase.
- Direct BYOK remains a developer-only experiment. All direct mobile provider calls fail closed outside DEBUG, independently of saved keys/consent. This is an intentional release gate, not a claim that the mobile-key architecture is secure enough for TestFlight. A release-safe reviewed integration is required before connected AI is offered to friends.
- No arbitrary provider endpoints, provider fallback, or shared developer credential. Use fixed provider/model pairs. Provider changes and permission changes invalidate outbound chat history. Offline messages are not queued for later transmission.
- User-facing setup guide and local usage estimates are informational. Do not frame BYOK as a guaranteed exemption from App Review payment rules.

## 2. Source-based findings and controls

| Risk at baseline | Priority | Change / status |
|---|---|---|
| A saved Claude key automatically enables AI without a separate sharing grant | P0 | Explicit provider-specific grant for submitted text and an optional separate saved-context grant; legacy key import does not grant consent. |
| Keychain update deleted old key and ignored status; no explicit device-only class | P0 | Separate provider items, checked writes/deletions, WhenUnlockedThisDeviceOnly, no synchronization, explicit legacy import. Rotate consent on replacement. Physical Keychain/reinstall/backup tests outstanding. |
| Provider key available to client process | P0 | DEBUG-only direct transport. Keychain does not protect against a compromised runtime. Secure account link or authenticated backend required for distribution. |
| AI reads saved health profile, injury notes, compact HealthKit rollups, location/equipment and plans | P0 | Context opt-in; read tools omitted and rejected when not allowed; personal sex/age require the existing separate profile consent. Exact birthday and cycle logs are excluded from automatic snapshots. User-submitted text can itself contain any personal data. |
| Old tool results or messages could be sent after provider/permission changes | P0 | Grant revision and demographic-sharing check at send/round boundaries, discard old outbound context, no cross-provider fallback; in-flight requests already sent cannot be recalled. |
| Direct URLSession.shared calls, provider response bodies in errors | P1 | Ephemeral private session, fixed HTTPS URLs, redirect rejection, no persistent cookie/cache/credential storage, generic errors without body, bounded payload/output/tool loop. Not TLS pinning; no claim to block OS-level network inspection. |
| Unmetered requests and accumulated chat history | P0 | Per-call reservation before dispatch, provider-reported input/output token settlement, uncertain calls retain estimate, bounded rounds and request bytes, adjustable per-device UTC-month estimated USD limit. No auto retry; actual charges can exceed estimates or occur despite timeout. |
| Offline stub invented meal/workout/summary values | P1 | Extraction/summary fail explicitly instead of inventing records. Manual logging unaffected. |
| Provider content/tool abuse | P0 | Preserve existing validation and explicit user confirmation of writes. Enforce tool allowlist and size/round bounds. Model safety and prompt injection red-team remain required. |
| Accidentally pasted keys | P1 | Reject recognizable API key patterns in outbound text; narrow tracked-source CI scan prints filenames only. Does not detect all credentials or scan full Git history. |
| Health database file protection, backup, crash diagnostics, deletion, recovery | P0 | Outstanding. SwiftData remains local-first; inspect actual device store/WAL/SHM protection and iCloud backup behavior; do not claim encryption or deletion guarantees before testing. |
| Repository exposure | P0 | Current tracked-source scan added, but full history and prior public exposure must be assessed, and any previously exposed key revoked. |

### Data flow

The Keychain holds only provider credentials. UserDefaults holds provider consent/preferences, not prompts or keys. Model requests include submitted text and, with additional permission, relevant saved summaries and tool results. The usage ledger stores only date, local random request ID, provider/model, feature, token counts, estimated USD cost and status; atomic file replacement, complete file protection, excluded from backup. Health data remains in existing SwiftData; this phase does not change that schema. Chat transcript remains in app memory, not a cloud chat history. Deleting a local chat or revoking consent does not delete provider-side data.

## 3. Official account linking — research and release gates

### Anthropic Linked billing (highest priority for hosted account linking)

Official docs: https://platform.claude.com/docs/en/manage-claude/oauth-apps/overview ; https://platform.claude.com/docs/en/manage-claude/oauth-apps/linked-billing ; https://platform.claude.com/docs/en/manage-claude/oauth-apps/linked-billing/set-up-your-app ; https://platform.claude.com/docs/en/manage-claude/oauth-apps/linked-billing/test-and-publish .

The current beta lets an eligible customer's Claude organization pay for its API requests. Register Nell as an OAuth app, configure an operator service account and backend, associate authenticated Nell users with user profiles/connections, and use the explicit customer-billing policy on every model request. Do not use a self-billed fallback. Link status, revocation, provider-side spend cap, eligibility, and test-user enrollment must be verified. Customer requires eligible API organization, not simply Claude subscription. No operator credentials, OAuth secrets or callback infrastructure have been created in this phase. Verify current beta contract before implementation.

### OpenAI Sign in with ChatGPT (potentially valuable; eligibility unresolved)

Official docs: https://developers.openai.com/siwc/quickstart ; https://developers.openai.com/siwc/native-mobile ; https://developers.openai.com/siwc/token-sharing-open-source ; https://developers.openai.com/siwc/token-sharing-open-source/sign-in .

Official plan-usage capability exists for eligible open-source/locally hosted clients and selected private partners. Identity-only sign-in does not authorize inference. Nell is currently a private repo: do not infer eligibility or enroll without owner decision. For approved integration use system browser, registered HTTPS universal link, PKCE/state/nonce, issuer/audience/signature checks, account-isolated token storage and serialized refresh/revocation. Use the documented Responses API scope/request contract, not the direct Chat Completions adapter. No reuse of Codex or ChatGPT session cookies/credentials. Do not assume ChatGPT subscription includes arbitrary API usage; check approved plan and billing paths.

### Google Gemini

Official docs: https://ai.google.dev/gemini-api/docs/openai ; https://ai.google.dev/gemini-api/docs/api-key ; https://ai.google.dev/gemini-api/terms .
The compatibility API supports function calls. No generally available consumer plan-billing authorization for this Nell use case was established during this review. A user-provided API key is not proof of paid tier. Google terms require adult use and paid services when making API clients available in EEA/UK/Switzerland; do not submit sensitive personal data to unpaid services. No clinical/medical advice. The DEBUG UI asks for explicit paid-project attestation, but does not verify it. Gemini cannot be released until paid-tier, purpose, agreement and consent suitability are confirmed. Provider-specific function metadata is carried for the Gemini adapter; real compatibility smoke tests still needed.

## 4. Usage accounting

Rates reviewed 2026-12-05 (standard USD per 1M tokens; no tax/FX/account discount): https://platform.claude.com/docs/en/about-claude/pricing ; https://developers.openai.com/api/docs/pricing ; https://ai.google.dev/gemini-api/docs/pricing .
Haiku 4.5: 1/5; Sonnet 4.6: 3/15; GPT-5.4-mini: 1.5/9; Gemini 3.1 Flash-Lite: 0.25/1.5. Fixed allowlisted models; current live availability and terms need smoke testing. Cached tokens conservatively cost full input rate; Claude cache writes estimated at 2x base. Request reservation uses serialized UTF-8 bytes + 1024 input overhead and requested maximum output, not an exact tokenizer. Unknown/failed calls remain counted, and a successful response settles at observed tokens even if estimate was lower. Display estimated costs separately from reservations. Limit is a local best-effort block, not a provider-enforced financial guarantee, survives ordinary restart but not device loss or tampering. Budget default $5 USD per UTC month; zero pauses requests. No Nell credits or payments. Future metered backend needs durable transactional ledger, idempotency, actual account limits and server-side validation.

## 5. Release checklist (not completed)

- [ ] Decide approved connection route with provider eligibility, agreements, app registration, privacy policy and data-retention terms. For production never embed a shared key or require users to copy privileged keys into the mobile app. OpenAI API key guidance: https://developers.openai.com/api/docs/guides/api-keys .
- [ ] App Review 5.1.1/5.1.2/5.1.3, digital goods/payment rules, privacy labels and required-reason APIs: https://developer.apple.com/app-store/review/guidelines/ ; https://developer.apple.com/app-store/app-privacy-details/ . Verify explicit permission before third-party AI sharing. No HealthKit information for ads/marketing/data mining. Audit all privacy manifests and app entitlements.
- [ ] GDPR legal basis and special-category data, DPIA, processor/controller roles, retention, transfers, data subject rights, minors/adult beta, French HDS applicability. Provider terms vary; local-first is not zero retention. Anthropic commercial default API retention typically 30 days with exceptions: https://privacy.claude.com/en/articles/7996866-how-long-do-you-store-my-organization-s-data ; OpenAI API data controls: https://developers.openai.com/api/docs/guides/your-data .
- [ ] Full repo and history secret scan, revoke any compromised keys, least-privilege GitHub permissions, dependency/CI audit.
- [ ] Signed physical-device Keychain, data protection/backup, permission revocation, offline behavior, account removal, store migration/recovery, accessibility and Live Activity privacy.
- [ ] Real provider contract tests with synthetic data only: each model route, tool result follow-ups, refusals/truncation, 401/403/429/timeouts, missing usage, cache/think token pricing, cancellation, concurrent reservations, provider-switch isolation; no keys in CI logs or artifacts.
- [ ] Red-team health advice, unsafe training, malformed data/tool calls, prompt injection, harmful nutrition advice, and manual operation without AI. Verify no hidden paid calls.
- [ ] Only after review, implement release-safe connection and TestFlight distribution. The DEBUG direct-key path is deliberately not a public release capability.

## 6. Follow-up implementation: device privacy and request lifecycle

- App switcher mitigation: an opaque view on inactive scenes, with a scene-owned window cover over app-owned sheets and navigation presentations, hidden accessibility content and no transition animation. This is based on Apple's scene snapshot guidance (https://developer.apple.com/documentation/uikit/preparing-your-ui-to-run-in-the-background). Physical-device snapshots, native alerts, keyboard, accessibility and multi-window behavior still require verification. It does not prevent screenshots or screen recording while open.
- Optional App Lock uses LocalAuthentication device-owner policy (Face ID/Touch ID/passcode). Enabling and disabling require authentication; stale authentication attempts are rejected after backgrounding. Device authentication must be available; no custom password or recovery bypass. This is interface protection, not an encrypted database or a replacement for OS device security. Workout state and the Live Activity bridge remain intact.
- AI consent changes, sensitive demographic edits/revocation and background transitions cancel active transport tasks where possible. New calls are blocked in background. Provider processing and charges already incurred cannot be recalled. No background AI requests are introduced.
- Request lifecycle has synthetic dependency-injected tests for denial before dispatch, revocation after reservation, actual cost settlement, permission changes after the response, timeout, malformed/oversized/truncated responses, historical model pricing and in-flight cancellation. Actual HTTPS responses are read with a byte limit; HTTP error bodies are discarded. New ledger entries preserve the original reservation and rate snapshot; historical model names do not invalidate old records.
- No health-store schema, storage URL, backup policy, or file-protection attributes changed. Audit store/WAL/SHM attributes and device-lock behavior on a physical device before changing those settings. No OAuth registration, backend deployment, provider secrets, real AI requests or payment integration in this iteration.

## 7. Data portability and distribution verification (2026-12-16)

- The Your data screen enumerates all 19 SwiftData entity types into five explicit export groups. Export is opt-in per group, JSON format v1, with original stored values, nulls, units from field names and relationship IDs. Legacy workout/set links receive export-local UUIDs. No keys, provider grants, AI usage ledger, conversation memory, app preferences or raw HealthKit samples. Selected profile preferences and free-text content are personal data; the user reviews and chooses a destination through the system exporter. There is no restore path, server upload, or automatic encrypted backup. Exports are bounded to 50,000 rows and 25 MB of serialized output; this is not a guaranteed process-memory bound.
- The current export scope is all persisted record types, not every possible preference or external-provider record. Full erasure still needs explicit reauthentication, a tested transactional dependency order, prevention of active-workout and HealthKit races, handling of onboarding defaults, and a defined treatment of backups/provider-side records. Do not delete database files or erase real data during CI.
- Expanded credential scanning to tracked text and reachable text blobs in a non-shallow checkout. Report only categories and safe references; no matched secrets. Python tests create disposable synthetic Git history and prove a deleted fixture is still detected. This cannot inspect unreachable objects, all remote refs not fetched, binaries, oversized blobs, archives or historical external exposure. Rotate any suspected compromised credentials separately.
- Added separate Release simulator build/test job verifying direct API-key activation and transport fail closed even with a synthetic grant. This is unsigned simulator verification, not App Store signing or provider approval. Keep the existing DEBUG and screenshot checks. No external OAuth application, payment configuration or API account changes.
- Repaired the screenshot helper to handle SwiftUI Form backed by a collection view/table, with real destination assertions. Added synthetic data inventory and export-confirmation captures, no real file saved in screenshot CI.
