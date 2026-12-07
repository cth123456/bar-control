# Charging control modes

## Product behavior

- **Follow macOS** is the default. Bar Control reads the native Manual Charge Limit and updates it only when the user adjusts the 80–100% control in Bar Control. Changes made in System Settings are read back into the menu and settings UI. It does not silently replace an unset native limit.
- **Custom band** stores an independent lower/upper interval (50–100%). The controller uses hysteresis: at/above the upper endpoint it moves to the lower endpoint; at/below the lower endpoint it charges toward the upper endpoint. The controls are a single two-thumb range slider.
- When custom mode ends, Bar Control restores both the original native-limit value and whether that native limit was enabled. Before sleep or quit it restores the native setting and reconnects wall power; after wake the running app reapplies custom mode.
- Native PowerUI controls 80–100%. Values 50–79 require the privileged helper's validated `charge-limit` command, a read-back from PowerUIAgent, and CHIE wall-power switching when the battery must discharge below 80%. If helper installation or read-back fails, the selected range is rolled back or reported as ineffective; the UI must not claim success.
- Optimized Battery Charging is not toggled automatically. In custom mode it can compete with a manual limit; the UI should explain this and leave the user's system preference untouched.

## External implementation research (2026-12-04)

- AlDente FAQ: <https://apphousekitchen.com/faq/> — on supported macOS releases AlDente writes the built-in macOS charge limit, so its 80–100% setting is visible in System Settings. It exposes a separate opt-in for limits below 80% and recommends disabling Optimized Battery Charging to avoid competing policies.
- Chargectl: <https://github.com/tyldra/chargectl> — Apache-2.0, public repository (4 stars at inspection; pushed 2026-12-02). Its docs and `Daemon/MacOSChargeLimit.swift` describe reading/saving the user's original PowerUIAgent limit, using `PowerUISmartChargeClient` for 80–100%, writing `mclLimitValue` plus the `com.apple.smartcharging.defaultschanged` notification below 80%, and using the CHIE wall-power switch below the native floor. Its daemon restores the original system limit when it hands control back.
- Bar Control references the documented behavior and implements its own constrained helper command; it does not copy Chargectl source. Bar Control does not silently disable Optimized Battery Charging.

## Verification boundary

Unit tests cover interval normalization, hysteresis and policy limits. Hardware validation below 80% still requires installing/updating the privileged helper and verifying the PowerUIAgent read-back on the target Mac. A passing build alone is not proof that every firmware accepts the low-range path.
