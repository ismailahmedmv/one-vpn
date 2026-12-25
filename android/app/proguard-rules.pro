# Keep One VPN model classes and service entrypoints intact under R8.
-keep class app.onevpn.model.** { *; }
-keep class app.onevpn.vpn.OneVpnService { *; }
-keep class app.onevpn.vpn.OneVpnTileService { *; }
# Keep gomobile-generated Cloudflare WARP MASQUE bindings intact under R8.
-keep class onevpncore.** { *; }
-keep class go.** { *; }
