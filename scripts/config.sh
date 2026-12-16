# Fleet settings for the UT-AV F1TENTH cars. Sourced by bootstrap.sh.
#
# Everything a person might need to change lives here, so the stage scripts
# never need editing for a new branch, network or camera.

# The documentation website. The messages the setup prints link to its pages.
DOCS_URL="https://ut-av.pages.dev"

# --- Software versions ------------------------------------------------------
#
# The branches every car follows. `--update` brings a car up to their newest
# commit; changing a ref here moves airfield and its recipes over on the next
# run of the airfield stage.
AIRFIELD_REPO="https://github.com/airfield/airfield.git"
AIRFIELD_REF="master"
AIRFIELD_RECIPES_REPO="https://github.com/airfield/packages.git"
AIRFIELD_RECIPES_REF="master"
ROBORACER_WS_REPO="https://github.com/ut-av/roboracer_ws.git"
ROBORACER_WS_REF="master"

# The workspace must sit directly in the home folder: the plans refer to
# $HOME/roboracer_ws.
WS_NAME="roboracer_ws"

# Don't download the 2 GB desktop simulator. The car never uses it.
SKIP_SIMULATOR=1

# Packages that need an airfield.yaml before anything can be built. vnc and
# rviz2 are part of roboracer_ws itself; the rest are cloned by
# `airfield subpackages checkout`.
REQUIRED_PACKAGES=(amrl_msgs av_description av_navigation leg_detector orin_rp2_csi
                   ut_automata vnc rviz2)

# Packages with no code to compile, only a container image: the VNC desktop
# and RViz, which the plans draw on display :9. The build stage makes their
# images ahead of time.
IMAGE_ONLY_PACKAGES=(vnc rviz2)

# --- Network ----------------------------------------------------------------
WIFI_SSID="utexas-iot"
# Wi-Fi password is kept out of git. Already-configured cars already have a
# saved NetworkManager profile. On a freshly flashed car, pass WIFI_PSK in
# the environment (`WIFI_PSK=... sudo -E ./scripts/bootstrap.sh`), save
# `WIFI_PSK="..."` in gitignored `scripts/config.local.sh`, or enter it when
# bootstrap.sh prompts interactively.
WIFI_PSK="${WIFI_PSK:-}"
_CONFIG_DIR="${THIS_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
if [ -f "$_CONFIG_DIR/config.local.sh" ]; then
    # shellcheck source=/dev/null
    source "$_CONFIG_DIR/config.local.sh"
fi
unset _CONFIG_DIR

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
LIDAR_ADDRESS="192.168.0.10"

# --- System -----------------------------------------------------------------
# Every car is flashed with this JetPack; "JetPack version" on the website's Car
# Bring-Up page says why. The check only warns on a mismatch; roboracer_ws's
# airfield.yaml (base_image:) is what actually has to agree.
FLEET_L4T_RELEASE="39.2.1"     # JetPack 7.2.1

SWAP_SIZE_GB=16
POWER_MODE="MAXN_SUPER"        # a NAME from /etc/nvpmodel.conf

# CSI camera overlay, as named by `sudo /opt/nvidia/jetson-io/config-by-hardware.py -l`.
# "Camera IMX219 Dual" enables both CSI ports, so a single IMX219 works on either one.
# Leave empty to skip.
CSI_CAMERA="Camera IMX219 Dual"
