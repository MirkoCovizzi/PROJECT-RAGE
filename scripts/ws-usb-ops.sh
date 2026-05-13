#!/usr/bin/env bash

set -Eeuo pipefail

declare -A COLOR
COLOR['END']='\033[0m'
COLOR['RED']='\033[0;91m'
COLOR['GREEN']='\033[0;92m'
COLOR['CYAN']='\033[0;96m'

msg() {
  printc "CYAN" "  ${*}"
}

printc() {
  local color="$1"
  shift
  echo -e "${COLOR[$color]}$*${COLOR['END']}"
}

exit_error() {
  printc "RED" "Error: ${*}" >&2
  exit 1
}

help() {
  cat >&2 <<EOF
Usage:
  $0 <TTY_DEVICE> [options...]

Description:
  Attach or detach a USB serial character device node (e.g. /dev/ttyUSB0
  or /dev/ttyACM0) directly to an LXC container managed by Workshop.

  This is a temporary workaround because workshop does not yet provide
  native support for USB interfaces.

Arguments:
  TTY_DEVICE
      Path to the host TTY device (e.g. /dev/ttyUSB0).

      NOTE:
        Prefer using a persistent device path such as:
          /dev/serial/by-id/<device-id>

        Device names like /dev/ttyUSB0 or /dev/ttyACM0 are assigned
        dynamically and may change across reboots or reconnections,
        which can lead to inconsistent behavior.

Options:
  -h, --help
      Display this help message and exit.

  -d, --detach
      Detach the character device from the container.

EOF
  exit 1
}

# Check if yq is installed with the right version
if [[ "$(yq --version)" != *v4* ]]; then
  exit_error "Please install yq v4."
fi

# The directory of the script
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
# Repo root is 1 levels up from scripts/
WORKSHOP_ROOT=$(realpath "${SCRIPT_DIR}/../")
TTY_DEVICE=
DETACH=0
# This loop manually processes long options before getopts gets to them.
while [[ "$#" -gt 0 ]]; do
  case "$1" in
  -h | --help)
    help
    ;;
  -d | --detach)
    DETACH=1
    shift
    ;;
  -*)
    printc "RED" "Error: Unknown option: $1" >&2
    help
    ;;
  *)
    # Positional arguments
    if [[ -z "$TTY_DEVICE" ]]; then
      TTY_DEVICE="$1"
    else
      printc "RED" "Error: Too many positional arguments" >&2
      help
    fi
    shift
    ;;
  esac
done

DEVICE_NAME=$(basename "$TTY_DEVICE")
DEVICE_NAME="${DEVICE_NAME:0:63}"

# Error out if no TTY device was provided
[[ -z "$TTY_DEVICE" ]] && help

msg "Checking if the provided character device ${TTY_DEVICE} exists..."
if [ ! -c "${TTY_DEVICE}" ]; then
  exit_error "Device ${TTY_DEVICE} not found. Please provide a valid character device path."
fi

WORKSHOP_FILE=$WORKSHOP_ROOT/workshop.yaml
msg "Checking for ${WORKSHOP_FILE}..."
if [ ! -f "$WORKSHOP_FILE" ]; then
  exit_error "workshop.yaml not found, please make sure that the workshop.yaml file exists"
fi

msg "Checking if the workshop is launched..."
status=$(workshop list --no-headers | awk '{print $2}')
# Handle all possible states of the workshop, only proceed if it's "Ready",
# otherwise exit with an error message guiding the user on what to do next
case "$status" in
"Ready")
  msg "Workshop is ready, proceeding with USB attachment..."
  ;;
"Off")
  exit_error "Workshop is not launched, please launch the workshop first"
  ;;
"Stopped")
  exit_error "Workshop is stopped, please start the workshop first"
  ;;
"Pending")
  exit_error "Workshop is pending, please wait a bit and try again"
  ;;
"Waiting")
  exit_error "Workshop is waiting for the container to be ready, please wait a bit and try again"
  ;;
"Error")
  exit_error "Workshop is in error state, please check the workshop logs for more details"
  ;;
*)
  exit_error "Workshop is in an unexpected/unknown state: $status."
  ;;
esac

if [ ! -f "${WORKSHOP_ROOT}"/.workshop.lock ]; then
  exit_error ".workshop.lock not found, please run this script from workshop root directory"
else
  msg "Found .workshop.lock, proceeding with USB attachment..."
fi

workshop_sha=$(cat "$WORKSHOP_ROOT"/.workshop.lock)
workshop_name=$(yq eval '.name' "$WORKSHOP_FILE")

# Grab the LXC project for workshop, usually the format is workshop.$USER or workshop.$(id -u)
LXC_PROJECT=$(lxc project list -f compact | grep -E "workshop\." | grep -v "workshop\.root" | awk '{print $1}')

msg "Checking presence of workshop container on lxc project: $LXC_PROJECT..."
CONTAINER_NAME="$workshop_name"-"$workshop_sha"
lxc --project "$LXC_PROJECT" list --columns=nsacPt "$CONTAINER_NAME"

if [ "$DETACH" -eq 1 ]; then
  msg "Detaching device $DEVICE_NAME from container $CONTAINER_NAME..."
  lxc --project "$LXC_PROJECT" config device remove "$CONTAINER_NAME" "$DEVICE_NAME"

  printc "GREEN" "Success! The usb-serial device $DEVICE_NAME was detached from the container"

  # Cleanup symlink
  TARGET_DEVICE=$(readlink -f "$TTY_DEVICE")
  [[ "$TTY_DEVICE" == *serial/by-id* ]] && workshop exec "$workshop_name" -- sudo rm -rf "$TARGET_DEVICE"
  exit 0
fi

msg "Adding USB device to container $CONTAINER_NAME with device name $DEVICE_NAME..." # uid=root gid=dialout
lxc --project "$LXC_PROJECT" config device add "$CONTAINER_NAME" "$DEVICE_NAME" unix-char source="$TTY_DEVICE" path="$TTY_DEVICE" uid=0 gid=20 required=false

# In case the user passed the /dev/serial/by-id/<device>, create a Symlink at /dev/tty<same as host>
if [[ "$TTY_DEVICE" == *serial/by-id* ]]; then
  TARGET_DEVICE=$(readlink -f "$TTY_DEVICE")
  msg "Symlink character device to be available at $TARGET_DEVICE like in the host"
  workshop exec "$workshop_name" -- sudo ln -s "$TTY_DEVICE" "$TARGET_DEVICE"
fi

# This could be added on the setup-project hook, but we want to do it here to avoid mixing this hack with the proper use of workshop
msg "Adding workshop user to dialout group to allow access to the USB device..."
workshop exec "$workshop_name" -- sudo usermod -aG dialout workshop

printc "GREEN" "Success! The usb-serial device should be available inside the container under: $TTY_DEVICE"
