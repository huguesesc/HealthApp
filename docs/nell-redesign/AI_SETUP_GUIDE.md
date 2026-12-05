# Nell AI setup guide (developer testing)

Nell's manual features work without AI. There are no Nell credits or purchases. The development build can use a dedicated user-owned provider key, but connected AI is blocked in distributed Release builds until the security/provider review is complete.

1. Choose Anthropic, OpenAI or Google Gemini in Settings → AI connection.
2. Follow the provider's official account/project and API key documentation. Consumer subscriptions and API billing are not automatically interchangeable. Use a dedicated test key with the narrowest permissions and provider-side spend controls. Do not share or paste the key into chat, screenshots or source control.
3. Save it in Nell's provider-specific device-only Keychain. An old Claude key can be explicitly imported, without granting consent.
4. Read the provider's data policy. Enable sharing of submitted messages only if you agree. Saved health context is separately optional, and Gemini requires a paid-project attestation for adult development testing. Exact birthday and cycle records are not automatically included. Never use free-tier Gemini for sensitive data.
5. Set a local USD monthly budget in AI usage and budget. Verify models using synthetic requests (these may be billed). Local estimates cover Nell's own requests, not the whole provider account, and are not an invoice or hard spending cap.
6. Disable or disconnect whenever desired. Clear keys and revoke them at the provider when finished. Local removal does not erase already-transmitted data. Use New conversation to clear the local chat and unsaved proposals without deleting saved health records.

Official links:
- Anthropic: https://platform.claude.com/docs/en/ ; https://platform.claude.com/docs/en/about-claude/pricing ; https://privacy.claude.com/
- OpenAI: https://developers.openai.com/api/docs/ ; https://developers.openai.com/api/docs/pricing ; https://developers.openai.com/api/docs/guides/your-data
- Gemini: https://ai.google.dev/gemini-api/docs ; https://ai.google.dev/gemini-api/docs/pricing ; https://ai.google.dev/gemini-api/terms

Official account linking remains an investigation, not an enabled feature. See AI_SECURITY_AND_PROVIDER_ROADMAP.md.
