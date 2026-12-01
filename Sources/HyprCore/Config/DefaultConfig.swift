import Foundation

public enum DefaultConfig {
    public static let appsText = """
    # App rules. HyprOSX Settings writes this file; the main config sources it.
    # Example: windowrule = float on, match:class com\\.apple\\.calculator

    """

    public static let text = """
    # HyprOSX config, in Hyprland's format: https://wiki.hypr.land/Configuring/
    # HyprOSX reloads this file when you save it. Errors show in the menu bar and in `hyprctl configerrors`.

    source = ./apps.conf

    $mainMod = ALT

    general {
        gaps_in = 5
        gaps_out = 20
        border_size = 2
        col.active_border = rgba(33ccffee) rgba(00ff99ee) 45deg
        col.inactive_border = rgba(595959aa)
        layout = dwindle
    }

    decoration {
        rounding = 10
    }

    animations {
        enabled = true
        bezier = easeOutQuint, 0.23, 1, 0.32, 1
        bezier = easeInOutCubic, 0.65, 0.05, 0.36, 1
        bezier = linear, 0, 0, 1, 1
        bezier = almostLinear, 0.5, 0.5, 0.75, 1
        bezier = quick, 0.15, 0, 0.1, 1
        animation = global, 1, 10, default
        animation = border, 1, 5.39, easeOutQuint
        animation = windows, 1, 4.79, easeOutQuint
        animation = windowsIn, 1, 4.1, easeOutQuint, popin 87%
        animation = windowsOut, 1, 1.49, linear, popin 87%
        animation = fadeIn, 1, 1.73, almostLinear
        animation = fadeOut, 1, 1.46, almostLinear
        animation = fade, 1, 3.03, quick
        animation = workspaces, 1, 1.94, almostLinear, fade
        animation = workspacesIn, 1, 1.21, almostLinear, fade
        animation = workspacesOut, 1, 1.94, almostLinear, fade
    }

    dwindle {
        pseudotile = true
        preserve_split = true
    }

    master {
        new_status = master
    }

    bind = CTRL CMD, 1, placeactive, 33.33% 100% 0 0
    bind = CTRL CMD, 2, placeactive, 33.33% 100% 33.33% 0
    bind = CTRL CMD, 3, placeactive, 33.33% 100% 66.67% 0
    bind = CTRL CMD, C, placeactive, 49% 100% 17% 0

    """
}
