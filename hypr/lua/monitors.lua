-- Matched by description, not connector name: the NVIDIA and AMD drivers race at
-- boot, and whichever loads first takes DP-1/HDMI-A-1, so connector names change
-- between boots (seen 2026-12-22: DP-2/DP-3/HDMI-A-1 became DP-4/DP-5/HDMI-A-2).
-- If you regenerate this with nwg-displays, turn on its "Use desc" option.

hl.monitor({
    output = "desc:FUE FUERAN1080240 0x624DA746",
    mode = "1920x1080@60.0",
    position = "0x0",
    scale = 1.0,
    vrr = 0
})
hl.monitor({
    output = "desc:XHS XR32UMH 0000000000001",
    mode = "3840x2160@120.0",
    position = "1920x0",
    scale = 1,
    vrr = 0,
    transform = 1
})
hl.monitor({
    output = "desc:ASUSTek COMPUTER INC PG32UCDP S8LMQS059127",
    mode = "3840x2160@240.02",
    position = "4080x1680",
    scale = 1,
    vrr = 0
})
