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
git clone git@github.com:ut-av/ot_orin_ros2.git ~/ot_orin_ros2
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
stage scripts for these. `config.sh` holds the Wi-Fi password, which is one
reason this repository is private: keep it out of the website.

## Branches, and what to do when the `jacob` PRs are merged

For now every car runs the `jacob` branch of airfield, its recipes,
roboracer_ws, and most ROS package repos. Three package repos (`amrl_maps`,
`amrl_msgs`, `mpu6050driver`) keep their `jacob` branch only on utav19, so
the workspace stage copies them from there over SSH. utav19 has to be on and
reachable for that, and it asks for utav19's password once.

Once those branches are merged into `master`:

1. In `scripts/config.sh`, set `AIRFIELD_REF`, `AIRFIELD_RECIPES_REF` and
   `ROBORACER_WS_REF` to `master`. Delete the `JACOB_*` settings and the
   `UTAV19_SSH` line.
2. In `scripts/stages/60_workspace.sh`, delete the function marked
   `TRANSITIONAL` and its call.
3. On each car, run `sudo scripts/bootstrap.sh --only airfield,workspace,build`.
   It moves airfield and its recipes over by itself. It never switches the
   branch of a repo that already exists, because someone's work might be on
   it. Instead it prints the command to switch each one.
4. On the website, remove the note about `jacob` branches under "Setting up
   another machine" on the Airfield page.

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
