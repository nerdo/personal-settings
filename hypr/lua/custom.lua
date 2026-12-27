-- Personal Hyprland customizations.
--
-- Symlinked in as ~/.config/hypr/custom.lua. hyprland.lua requires this file
-- LAST, so anything set here overrides the ML4W defaults — which is the whole
-- point: ML4W replaces its own conf/*.lua files on every update, this file it
-- leaves alone.
--
-- NOTE: the load path moved with the Lua migration. It used to be
-- conf/custom.conf; it is now custom.lua at the TOP level of ~/.config/hypr.

-- SDL version
hl.env("SDL_VIDEODRIVER", "wayland")

-- NVIDIA environment (LIBVA_DRIVER_NAME, __GLX_VENDOR_LIBRARY_NAME)
require("conf.environments.nvidia")

hl.config({
    -- Enable logging for debugging freezes
    debug = {
        disable_logs = false,
    },

    -- Active window highlighting
    general = {
        border_size = 3,
        col = {
            active_border = { colors = { "rgba(ff8c00ff)", "rgba(ff5500ff)" }, angle = 45 },
            inactive_border = outline_variant,
        },
    },

    decoration = {
        dim_inactive = true,
        dim_strength = 0.15,
    },

    -- Input tuning (was in conf/keyboard.conf before ml4w overwrote it).
    -- Overrides input.lua, which ML4W rewrites on update.
    input = {
        -- ML4W sets grp:alt_shift_toggle (switch keyboard language). With it, holding
        -- Alt and Shift together never reaches Hyprland as Alt+Shift, so every
        -- ALT + SHIFT bind in nerdo-keybindings.lua is dead. There is only one layout.
        kb_options = "",
        sensitivity = -0.2,
        force_no_accel = true,
        natural_scroll = true,
        repeat_delay = 150,
        repeat_rate = 30,
    },

    -- Keep XWayland (most games) at scale 1 so fullscreen sizing/cursor mapping
    -- stays correct across the rotated + 240Hz layout.
    xwayland = {
        force_zero_scaling = true,
    },

    -- Start with the cursor and focus on the ASUS. Without this Hyprland uses the
    -- first monitor it detects, which is the fake HDMI display: the desktop then
    -- looks dead, because the cursor and the launcher are on a screen nobody can
    -- see (2026-12-22 and 2026-12-25). Do not replace it with a focus call in
    -- hyprland.start: that event fires before the ASUS is detected.
    cursor = {
        default_monitor = "desc:ASUSTek COMPUTER INC PG32UCDP S8LMQS059127",
    },
})

-- -----------------------------------------------------
-- Primary monitor + multi-display behavior
-- -----------------------------------------------------

-- Pin workspace 1 and the default new-workspace target to the 240Hz ASUS (DP-3).
-- Using desc: so it survives DP port reshuffles. This stops the rotated panel
-- from grabbing workspace 1 at startup.
hl.workspace_rule({
    workspace = "1",
    monitor = "desc:ASUSTek COMPUTER INC PG32UCDP S8LMQS059127",
    default = true,
})

-- Mark the 240Hz ASUS as the XWayland/X11 *primary* output (connector looked up by
-- EDID name: connector names change between boots). Hyprland enumerates
-- XWayland outputs in connector order (DP-2 = id 1, before DP-3 = id 2), so without
-- this, fullscreen games target the vertical DP-2. Running xrandr also forces
-- XWayland up early. See Hyprland issue #1428. Re-run manually if a hotplug resets it.
--
-- exec-once has no direct Lua equivalent; the hyprland.start event is the
-- replacement (same semantics: fires at compositor start, not on config reload).
hl.on("hyprland.start", function()
    hl.exec_cmd("sleep 1 && xrandr --output \"$(~/personal/settings/hypr/scripts/monitor-connector.sh PG32UCDP)\" --primary")

    -- Keep the portrait wallpaper on the vertical monitor. ML4W applies one
    -- wallpaper to every output, so DP-2 is overwritten at login and on each
    -- wallpaper change; this watches and puts it back. See the script header.
    hl.exec_cmd("~/personal/settings/hypr/scripts/wallpaper-per-monitor.sh --watch")
end)

-- -----------------------------------------------------
-- Remote play: workspace 2 belongs to the fake HDMI display (matched by desc).
-- A Steam game window moves to workspace 2 only when a Steam window is already
-- there (Steam Big Picture on HDMI-A-1); when Steam is on DP-3, games stay on
-- the monitor Steam is on.
-- -----------------------------------------------------
hl.workspace_rule({
    workspace = "2",
    monitor = "desc:FUE FUERAN1080240 0x624DA746",
    default = true,
})

hl.on("window.open", function(w)
    if w.class and w.class:match("^steam_app_") then
        local steam_on_fake = false
        for _, other in ipairs(hl.get_windows()) do
            if other.class == "steam" and other.workspace.id == 2 then
                steam_on_fake = true
                break
            end
        end
        if steam_on_fake then
            hl.dispatch(hl.dsp.window.move({ window = "address:" .. w.address, workspace = "2", silent = true }))
        end
    end
end)
