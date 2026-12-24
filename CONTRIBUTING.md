# Contributing to One VPN

Thank you for helping improve One VPN!

## Guidelines

1. **Non-GPL License Compliance**: Do not copy or link GPL-licensed code into the repository. Verify the license of every new dependency before opening a pull request.
2. **No Secrets or Personal Identifiers**: Never commit certificates, `.p8` keys, `.jks` keystores, provisioning profiles, Apple Team IDs, or personal server endpoints. Put local signing settings in `ios/LocalSigning.xcconfig` (gitignored).
3. **Shared Routing Parity**: Edit source lists in `tools/routing/` and run `python3 tools/build_routing_lists.py` so iOS and Android assets stay identical.
4. **Tests**: Ensure `OneVPNTests` passes (locally or on the `iOS build` GitHub Actions workflow) before requesting review.
5. **Design Consistency**: Keep both Light and Dark Apple Liquid Glass themes clean, uncluttered, and free of third-party marketing jargon.
