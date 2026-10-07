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

## Branches, and what to change as the `jacob` PRs merge

roboracer_ws and its package repos are merged into their normal branches, so
cars follow `master` for those. Two pieces still run from `jacob`, because
roboracer_ws relies on their new features (the shared workspace mount,
`pull_base_image`) and they break with the July versions on `master`:

| When this merges into `master` | Then |
|---|---|
| `airfield/airfield` (the tool) | Set `AIRFIELD_REF="master"` in `scripts/config.sh`. |
| `airfield/packages` (the recipes), after the tool | Set `AIRFIELD_RECIPES_REF="master"`. Then delete this section. |

After each change, on each car:

```bash
git -C ~/ot_orin_ros2 pull
sudo ~/ot_orin_ros2/scripts/bootstrap.sh --update --only airfield,workspace,build
```

It moves airfield and its recipes over by itself. It never switches the
branch or source of a repo that already exists, because someone's work might
be on it. The workspace stage prints the commands instead: for `~/roboracer_ws`
when it's on another branch, and for each package repo that isn't on the
repository and branch `roboracer_ws/airfield.yaml` lists. Cars set up before
October 2026 see this once: their packages were on `jacob` branches, and
`amrl_msgs` now comes from `ut-av/amrl_msgs`.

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
