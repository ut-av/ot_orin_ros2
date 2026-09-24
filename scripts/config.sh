# Fleet settings for the UT-AV F1TENTH cars. Sourced by bootstrap.sh.
#
# Everything a person might need to change lives here, so the stage scripts
# never need editing for a new branch, network or camera.

# The documentation website. The messages the setup prints link to its pages.
DOCS_URL="https://ut-av.pages.dev"

# --- Software versions ------------------------------------------------------
#
# Until the `jacob` pull requests are merged, every car runs the `jacob` branch
# of airfield, its dependency recipes, and roboracer_ws. Once they're merged,
# set all three to `master`, re-run `bootstrap.sh --only airfield` on each car,
# and delete the TRANSITIONAL block in stages/60_workspace.sh.
AIRFIELD_REPO="https://github.com/airfield/airfield.git"
AIRFIELD_REF="jacob"
AIRFIELD_RECIPES_REPO="https://github.com/airfield/packages.git"
AIRFIELD_RECIPES_REF="jacob"
ROBORACER_WS_REPO="https://github.com/ut-av/roboracer_ws.git"
ROBORACER_WS_REF="jacob"

# The workspace must sit directly in the home folder: the plans refer to
# $HOME/roboracer_ws.
WS_NAME="roboracer_ws"

# Don't download the 2 GB desktop simulator. The car never uses it.
SKIP_SIMULATOR=1

# Packages that need an airfield.yaml before anything can be built. vnc, rviz2
# and foxglove_bridge are part of roboracer_ws itself; the rest are cloned by
# `airfield subpackages checkout`.
REQUIRED_PACKAGES=(amrl_maps amrl_msgs av_description av_navigation leg_detector
                   mpu6050driver orin_rp2_csi ut_automata vnc rviz2 foxglove_bridge)

# TRANSITIONAL (delete once the package repos' `jacob` work is merged into the
# branches roboracer_ws/airfield.yaml lists; see stages/60_workspace.sh).
# Packages whose `jacob` branch is on GitHub:
JACOB_ON_GITHUB=(av_description av_imitation av_navigation av_recorder av_sim
                 leg_detector orin_rp2_csi)
# Packages whose `jacob` branch exists only on utav19, because nobody here can
# push to their upstream repos (ut-amrl, nathantsoi). utav19 predates the
# utavXX account naming, so its account is still `orin`.
JACOB_ON_UTAV19=(amrl_maps amrl_msgs mpu6050driver)
UTAV19_SSH="orin@10.1.0.119"

# --- Network ----------------------------------------------------------------
WIFI_SSID="utexas-iot"
WIFI_PSK="REDACTED_WIFI_PSK"

# WireGuard VPN to robofleet. Each car's address comes from its name:
# utavXX -> 10.1.0.1XX, atXX -> 10.1.0.(59+XX).
WG_SERVER_PUBKEY="AANZBeRHBxUGO1W6Flq63ThnlJlxT93XNuGtqiwPz1w="
WG_ENDPOINT="robofleet.csres.utexas.edu:51820"
# Traffic for 10.0.0.x and 10.1-3.x.x goes through the VPN. Everything else
# goes straight out over Wi-Fi.
WG_ALLOWED_IPS="10.0.0.0/24,10.1.0.0/16,10.2.0.0/16,10.3.0.0/16"

# Hokuyo UST-10LX lidar: fixed at 192.168.0.10, reached through the Orin's
# Ethernet port. Leave LIDAR_IFACE empty to pick the first en* port
# (enP8p1s0 on the Orin Nano dev kit).
LIDAR_IFACE=""
LIDAR_HOST_ADDRESS="192.168.0.1/24"

# --- System -----------------------------------------------------------------
# Every car is flashed with this JetPack; "JetPack version" on the website's Car
# Bring-Up page says why. The check only warns on a mismatch; roboracer_ws's
# airfield.yaml (base_image:) is what actually has to agree. utav19, the
# development car, is the one car still on 39.2.0 (JetPack 7.2.0).
FLEET_L4T_RELEASE="39.2.1"     # JetPack 7.2.1

SWAP_SIZE_GB=16
POWER_MODE="MAXN_SUPER"        # a NAME from /etc/nvpmodel.conf

# CSI camera overlay, as named by `sudo /opt/nvidia/jetson-io/config-by-hardware.py -l`.
# "Camera IMX219 Dual" enables both CSI ports, so a single IMX219 works on either one.
# Leave empty to skip.
CSI_CAMERA="Camera IMX219 Dual"
