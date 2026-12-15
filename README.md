<img src="workflow/icon.png" alt="Green battery with a lightning bolt" width="72" align="right">

# Alfred Battery Charging

[![Release downloads](https://img.shields.io/github/downloads/roelleor/alfred-battery-charging/total?label=release%20downloads)](https://github.com/roelleor/alfred-battery-charging/releases)

An Alfred workflow for the Mac battery charge limit. Check your battery status, set a charge limit for everyday use, or temporarily charge to 100% before unplugging.

**[Download the latest Battery Charging workflow](https://github.com/roelleor/alfred-battery-charging/releases/latest/download/Battery-Charging.alfredworkflow)**

Double-click the downloaded file, choose **Import** in Alfred, then type `charge` to see the available commands.

## What’s new in 1.5

Type `charge status` or `top up`. When a newer version is available, select **Update available** and press Return to download it. Open the downloaded file to confirm the update in Alfred. If you have 1.4 or earlier, use the download link above once to get this feature.

The workflow checks GitHub’s public release information in the background when you use these commands. It caches the result for a day and waits an hour before retrying a failed check. It sends no battery readings or timer settings. Checking for an update does not download the workflow.

The badge counts downloads of GitHub release files starting with v1.4. It excludes earlier direct file links and counts repeat downloads.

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

Run `/usr/bin/prove tests/*.t` to test timers, command results, and update checks with simulated battery, scheduler, and network responses. After rebuilding, run `python3 tests/timer.py` to exercise the packaged timer with a temporary deadline and a harmless callback.

## Publishing a release

Update the version in `workflow/info.plist`, rebuild, and commit the source and package together. Push an annotated tag matching that version, for example `v1.6`. GitHub Actions checks the package against the tag and source, then publishes it as `Battery-Charging.alfredworkflow` using the tag message as release notes. The README and Alfred always link to that filename on the latest release.

## Development disclosure

The workflow and its icons were created with AI assistance.
