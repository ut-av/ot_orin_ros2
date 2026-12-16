# ot_orin_ros2: F1TENTH car setup

The setup script for UT-AV's F1TENTH cars. It takes a car's Jetson Orin Nano
from "just flashed with JetPack 7.2.1" to "`scripts/up` launches the
navigation stack": the operating system, desktop, VPN, Docker, airfield, the
[roboracer_ws](https://github.com/ut-av/roboracer_ws) code, the car's
hardware, and the build.

**How to use it is on the documentation website:
[Car Bring-Up](https://ut-av.pages.dev/hardware/car_bringup/).** That page
covers flashing, running the script and its options, what each stage does, the
per-car jobs, updating, and troubleshooting. The messages the script prints
link to the website too.

In short, on the car:

```bash
git clone https://github.com/ut-av/ot_orin_ros2.git ~/ot_orin_ros2
tmux new -s setup
sudo ~/ot_orin_ros2/scripts/bootstrap.sh utav01      # --check to only report
```

The rest of this file is for people who change the script.

## Files

| File | What's in it |
|---|---|
| [scripts/bootstrap.sh](scripts/bootstrap.sh) | The entry point: options, preflight checks, the stages in order, the summary. |
| [scripts/stages/](scripts/stages/) | One file per stage: system, desktop, vpn, docker, airfield, workspace, hardware, build. Each step has a comment saying what it does and why. |
| [scripts/config.sh](scripts/config.sh) | Every setting: branches, Wi-Fi, VPN server, lidar address, swap size, power mode, camera, and the website address. |
| [scripts/lib.sh](scripts/lib.sh) | The helpers every step uses. |
| [scripts/remote_setup.sh](scripts/remote_setup.sh) | Runs `bootstrap.sh` on a car from a Linux or macOS laptop. |

## Settings

Everything you might change lives in `scripts/config.sh`. Don't change the
stage scripts for these. The Wi-Fi password (`WIFI_PSK`) is kept out of git:
pass it with `WIFI_PSK=... sudo -E ./scripts/bootstrap.sh`, store it in the
gitignored `scripts/config.local.sh`, or enter it when `bootstrap.sh` prompts
during initial bring-up.

## Adding a step

Keep to the pattern the scripts already use (see [scripts/lib.sh](scripts/lib.sh)):

1. **Check first.** Start with a read-only command that shows whether the step
   is already done, and do nothing if it is.
2. **Act through the helpers.** Make changes only with `run`, `run_as_user`,
   `write_file` or `write_config`, so `--check` can report them without making them.
3. **Say why.** The comment should explain why the car needs the step, not
   only what it does.
4. **Point at the website.** When a message sends someone somewhere, link to
   the page on `$DOCS_URL`, and update that page when a step changes what the
   car ends up with.
