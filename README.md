<img src="workflow/icon.png" alt="Green battery with a lightning bolt" width="72" align="right">

# Alfred Battery Charging

An Alfred workflow for the Mac battery charge limit. Check your battery status, set a charge limit for everyday use, or temporarily charge to 100% before unplugging.

**[Download Battery Charging.alfredworkflow](https://github.com/roelleor/alfred-battery-charging/raw/refs/heads/main/Battery%20Charging.alfredworkflow)**

Double-click the downloaded file, choose **Import** in Alfred, then type `charge` to see the available commands.

## What’s new in 1.4

Leaving at 17:30? Type `top up until 17:30` to charge toward 100% now and restore your usual limit at 17:30. Both `top up` and `charge status` show the active timer.

Version 1.4 reuses one [background agent](#background-activity) for every timer. macOS may notify you when it’s first registered. Changing the time or starting another top-up no longer registers a new background item.

## Compatibility

| Requirement | Details |
| --- | --- |
| Mac | Apple silicon. The included helper is built for arm64. |
| macOS | macOS Tahoe **26.4 or later**. Apple introduced the native [Charge Limit setting](https://support.apple.com/en-gb/102338) in 26.4. |
| Alfred | **5.1 or later** with the **Powerpack**. Workflows require the Powerpack, and the `charge` and `top up` shortcuts use [multiple keywords](https://www.alfredapp.com/help/workflows/advanced/keywords/), added in Alfred 5.1. |

Verified on macOS 26.6.2 with Alfred 5.7.3. The download includes the compiled helper. The helper uses macOS’s private PowerUI interface, so a future macOS update may require a workflow update.

## Commands

| Type in Alfred | What it does |
| --- | --- |
| `charge` | Shows Battery Charging Status, Set Battery Charge Limit, and the Top Up menu. |
| `charge status` | Shows your battery percentage, current limit, top-up status, and any active end time. |
| `charge limit` | Sets the charge limit to 80%. |
| `charge limit 85`, `charge limit 90`, or `charge limit 95` | Sets the selected charge limit. |
| `charge limit 100` | Turns the charge limit off. |
| `top up` | Shows the current battery and timer status alongside **Enable**, **Until**, and **Disable**. |
| `top up enable` | Requests macOS’s **Charge to Full Now** override. |
| `top up until 17:30` | Starts a top-up now and restores the saved charge limit at 17:30. |
| `top up disable` | Cancels the timer and resumes the saved charge limit. |

You can also prefix any top-up command with `charge`, for example `charge top up until 17:30`.

## Timed top-ups

With a limit of 80% to 95% set, type `top up until 17`, `top up until 1730`, or `top up until 17:30`. Alfred previews the new end time and time remaining. The current status stays visible below the command so you can compare it with the existing timer. If the time has passed, the preview says **tomorrow**. Press Return to start charging toward 100%. The time controls when the normal limit resumes. It doesn't guarantee the battery will be full by then.

A new `until` replaces the previous timer. Use `top up disable` to end early or `top up enable` to continue without a timer. Setting a charge limit also cancels the timer.

### Background activity

The first timed top-up registers one user LaunchAgent, `com.roelbousardt.alfred.batterycharging.timer`. macOS may show a background activity notification at registration. Subsequent timers reuse the same agent. Changing the end time updates a deadline file in Alfred’s Workflow Data folder.

The helper waits for a deadline or a change to that file without polling. If your Mac sleeps through the deadline, it checks on wake. If you're logged out, it checks at your next login. After expiry or cancellation the helper exits and the agent stays registered for next time.

Before deleting the workflow, cancel any active timer with `top up disable`. In Alfred Preferences, open the installed workflow’s folder in Terminal and run `/usr/bin/perl ./top-up.pl uninstall` to remove its agent.

## Build from source

On an Apple silicon Mac with Python 3 and the Xcode Command Line Tools, run the following from the repository root.

```sh
python3 build-workflow.py
```

This compiles the helper from [battery-charge.m](workflow/battery-charge.m) and rebuilds `Battery Charging.alfredworkflow` in the repository root.

Run `/usr/bin/prove tests/top-up.t` to test time parsing and timer transitions with simulated battery and scheduler commands. After rebuilding, run `python3 tests/timer.py` to exercise the packaged timer with a temporary deadline and a harmless callback.

## Development disclosure

The workflow and its icons were created with AI assistance.
