# ot_orin_ros2: F1TENTH car setup

Takes a UT-AV F1TENTH car's Jetson Orin Nano from "just flashed with JetPack
7.2.1" to "`scripts/up` launches the navigation stack". One command covers the
operating system, desktop, VPN, Docker, airfield, the
[roboracer_ws](https://github.com/ut-av/roboracer_ws) code, the car's
hardware, and the build.

- **Flashing** a new Jetson comes first: [docs/bringup.md](docs/bringup.md).
- **Everything after the flash** is `scripts/bootstrap.sh`. Each step in it
  has a comment saying what it does and why, so the scripts are the
  documentation.
- **Using the car** afterwards (plans, per-car tuning) is covered by
  roboracer_ws's [docs/AIRFIELD.md](https://github.com/ut-av/roboracer_ws/blob/master/docs/AIRFIELD.md).

## Run it

Every step checks first and only changes what's missing or wrong. That makes
it safe to run on a new car, on a half-set-up car, or again later to repair
one. The first run takes an hour or more, mostly for the build at the end, so
run it inside `tmux`. That way a dropped connection doesn't stop it.

**On the car.** This works from any laptop, Windows included (for example
through VS Code Remote-SSH):

```bash
ssh utav01@<car-ip>                  # the password is orin
git clone git@github.com:ut-av/ot_orin_ros2.git ~/ot_orin_ros2
tmux new -s setup
sudo ~/ot_orin_ros2/scripts/bootstrap.sh utav01
```

This repo is private, so the clone needs your GitHub access on the car: SSH
agent forwarding (`ForwardAgent yes` for the car in your laptop's
`~/.ssh/config`), or HTTPS with a token.

**From a Linux or macOS laptop** (or WSL), for example over the USB-C cable
right after flashing, before the car is on any network:

```bash
./scripts/remote_setup.sh utav01                  # over USB (192.168.55.1)
./scripts/remote_setup.sh utav01 10.1.0.101       # later, over the VPN
```

It copies this repo to the car and runs `bootstrap.sh` there.

### Options

```
sudo scripts/bootstrap.sh [<car-name>] [--check] [--only a,b] [--skip a,b] [--update] [--user NAME]
```

| Option | What it does |
|---|---|
| `<car-name>` | `utavXX` or `atXX`. Sets the hostname and the VPN address. You can leave it out when the hostname or the login account already has that form. |
| `--check` | Changes nothing. Runs every check and prints what would change. |
| `--only a,b` / `--skip a,b` | Runs only these stages, or all but these. |
| `--update` | Also brings airfield, its recipes, `~/roboracer_ws` and the ROS package repos up to the newest commit of their branch, then rebuilds the ROS packages. A repo with uncommitted changes or commits of its own is left alone. |
| `--user NAME` | The car's login account. The default is the account that ran `sudo`. |

## What it sets up

The stages run in this order. Each is one file in [scripts/stages/](scripts/stages/).

| Stage | What it does |
|---|---|
| `system` | Hostname, Wi-Fi (`utexas-iot`), each network card on its own MAC address (see below), DNS, clock sync, keeps JetPack at the flashed version, host packages, passwordless sudo, no crash pop-ups, fast SSH logins, a 16 GB swap file, the `MAXN_SUPER` power mode, `jetson_clocks` at boot, and the `dialout`/`i2c` groups. |
| `desktop` | Logs in automatically on the touchscreen, shows the car's name, IPs and load (conky), adds the "UT Automata GUI" and "Shutdown" buttons, turns the screen upside down, and turns off screen lock and pop-ups. |
| `vpn` | WireGuard to robofleet, with an address from the car's name (`utav01` gets 10.1.0.101). |
| `docker` | Docker, NVIDIA's container runtime (GPU and cameras in containers), and the `docker` group. |
| `airfield` | airfield installed with pipx, its dependency recipes, tab-completion, then `airfield doctor`. |
| `workspace` | Clones `~/roboracer_ws`, then its ROS package repos with `airfield subpackages checkout` and their submodules. Also sets the package branches (see below), writes `.air`, and checks every repo against GitHub: code that's behind can fail to build, and `--update` moves it forward. |
| `hardware` | The lidar's Ethernet address, the PlayStation-controller driver, the CSI camera overlay, and a check of the device group numbers the containers use. |
| `build` | The L4T base image, then `scripts/build` for the ROS packages. |

The end of the output lists anything that needs a reboot, anything left to
do by hand, and the per-car jobs only a person can do:

- **Register the car on robofleet.** A new car has to be registered with its VPN
  address and public key, both printed at the end. Until then it has no VPN.
- **Pair each game controller.**
- **Calibrate the driving** in `vesc.lua`.

## Settings

Everything you might change lives in [scripts/config.sh](scripts/config.sh):
the branches, the Wi-Fi, the VPN server, the lidar address, the swap size,
the power mode, and the camera. Don't change the stage scripts for these.

## JetPack

Every car runs JetPack 7.2.1 (L4T 39.2.1, `FLEET_L4T_RELEASE`). The build
stage makes a Docker base image that copies the car's exact L4T version, and
roboracer_ws's `airfield.yaml` names that one image, so the whole fleet has to
match. The script holds the JetPack packages so apt never upgrades them, and
it warns on a car with another version. utav19, the development car, is the
one exception: it's still on 7.2.0, so its build stage skips the base image.

## MAC addresses

Each car's network cards use their own MAC addresses, and nothing here sets
one. Versions of this script from July 2025 to June 2026 made the Wi-Fi card
claim another device's MAC address instead (spoofing), from a per-car list.
The `system` stage removes that setting if a car still has it, and checks
that every card uses its own address. If a car then can't get on
`utexas-iot`, register its own Wi-Fi MAC address for the network rather than
borrowing another device's.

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

## Adding a step

Keep to the pattern the scripts already use (see [scripts/lib.sh](scripts/lib.sh)):

1. **Check first.** Start with a read-only command that shows whether the step
   is already done, and do nothing if it is.
2. **Act through the helpers.** Make changes only with `run`, `run_as_user`,
   `write_file` or `write_config`, so `--check` can report them without making them.
3. **Say why.** The comment should explain why the car needs the step, not
   only what it does.
