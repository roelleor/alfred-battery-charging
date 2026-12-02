<img src="workflow/icon.png" alt="Green battery with a lightning bolt" width="72" align="right">

# Alfred Battery Charging

An Alfred workflow for the Mac battery charge limit. Check your battery status, set a charge limit for everyday use, or temporarily charge to 100% before unplugging.

**[Download Battery Charging.alfredworkflow](https://github.com/roelleor/alfred-battery-charging/raw/refs/heads/main/Battery%20Charging.alfredworkflow)**

Double-click the downloaded file, choose **Import** in Alfred, then type `charge` to see the available commands.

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
| `charge` | Shows the battery commands, including both Top Up options. |
| `charge status` | Shows your battery percentage, current limit, and whether a charge-limit top-up is active. |
| `charge limit` | Sets the charge limit to 80%. |
| `charge limit 85`, `charge limit 90`, or `charge limit 95` | Sets the selected charge limit. |
| `charge limit 100` | Turns the charge limit off. |
| `top up` | Shows **Top Up Enable** and **Top Up Disable**. |
| `top up enable` | Requests macOS’s **Charge to Full Now** override. |
| `top up disable` | Cancels an active charge-limit override and resumes the saved limit. |

The full shortcuts `charge top up enable` and `charge top up disable` work too.

For example, set `charge limit 85` for everyday use. Before heading out, run `top up enable` to charge toward 100%. To resume the 85% limit, choose **Top Up Disable**, identified by the red prohibition sign over its battery icon.

## Build from source

On an Apple silicon Mac with Python 3 and the Xcode Command Line Tools, run the following from the repository root.

```sh
python3 build-workflow.py
```

This compiles the helper from [battery-charge.m](workflow/battery-charge.m) and rebuilds `Battery Charging.alfredworkflow` in the repository root.

## Development disclosure

AI tools helped develop the workflow and create the Top Up Disable icon.
