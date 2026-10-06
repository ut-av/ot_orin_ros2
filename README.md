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

For now every car runs `jacob` branches of several repositories. They merge
separately, and each has its own follow-up. Merge the airfield tool first: its
recipes and roboracer_ws both rely on its new features (the shared workspace
mount, `pull_base_image`), and break with the old tool.

| When this merges into `master` | Then |
|---|---|
| `airfield/airfield` (the tool) | Set `AIRFIELD_REF="master"` in `scripts/config.sh`. |
| `airfield/packages` (the recipes), after the tool | Set `AIRFIELD_RECIPES_REF="master"`. |
| `ut-av/roboracer_ws`, after the tool | Set `ROBORACER_WS_REF="master"` straight away. New cars clone that branch, so the setup fails once `jacob` is deleted on GitHub. |
| This repository | Nothing to change. The website's clone command gets `master`, so merge this when the website's setup pages go live: until then a clone gets the old script. |
| The package repos: the `ut-av` ones whose `jacob` is on GitHub (`av_imitation` is merged already), plus `amrl_maps`, `amrl_msgs` (ut-amrl) and `mpu6050driver` (nathantsoi), whose `jacob` is only on utav19 because we can't push to those repos (they take a pull request from a fork) | Delete the `TRANSITIONAL` function in `scripts/stages/60_workspace.sh` and its call, and the `JACOB_*` and `UTAV19_SSH` settings in `scripts/config.sh`. Until then, keep every package's `jacob` branch on GitHub: the script switches cars to them, and stops with an error if one is gone. |
| All of the above | Delete this section. |

After each change, on each car:

```bash
git -C ~/ot_orin_ros2 pull
sudo ~/ot_orin_ros2/scripts/bootstrap.sh --only airfield,workspace,build
```

It moves airfield and its recipes over by itself. It never switches the
branch of a repo that already exists, because someone's work might be on it.
For `~/roboracer_ws` it prints the command to switch. Once the package repos
are merged, switch each car's packages back to the branch `airfield.yaml`
lists for them:

```bash
cd ~/roboracer_ws
for pair in amrl_maps:ros2 amrl_msgs:master av_description:master av_imitation:master \
            av_navigation:master av_recorder:master av_sim:master leg_detector:main \
            mpu6050driver:main orin_rp2_csi:master; do
  p=${pair%%:*}; b=${pair#*:}
  git -C packages/$p fetch origin && git -C packages/$p switch $b && git -C packages/$p pull --ff-only
done
```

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
