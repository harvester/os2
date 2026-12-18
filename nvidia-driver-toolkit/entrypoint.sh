#!/bin/bash

set -e

if [ -f /tmp/ready ]
then
  rm /tmp/ready
fi

# fix from: https://gitlab.com/nvidia/container-images/driver/-/commit/94324dc6dbaff191b72a734b7734710110d82198
# Create /dev/char directory if it doesn't exist inside the container.
# Without this directory, nvidia-vgpu-mgr will fail to create symlinks
# under /dev/char for new devices nodes.
create_dev_char_directory() {
	if [ ! -d "/dev/char" ]; then
		echo "Creating '/dev/char' directory"
		mkdir -p /dev/char
	fi
}

install_nvidia_driver() {
    local driver_location="$1"
    local kernel_module_type="$2"
    local installer_args=(-q --ui=none --no-systemd)

    if [ -n "$driver_location" ]; then
        echo "Installing nvidia driver from $driver_location"
        curl -o /tmp/NVIDIA.run -k "$driver_location"
        chmod +x /tmp/NVIDIA.run
        if [ -n "$kernel_module_type" ]; then
            echo "Using kernel module type: $kernel_module_type"
            installer_args+=("--kernel-module-type=$kernel_module_type")
        fi
        /tmp/NVIDIA.run "${installer_args[@]}"
    else
        echo "No driver location specified. Skipping driver installation..."
    fi
}

get_nvidia_driver_version() {
  local driver_location="$DRIVER_LOCATION"  # Default driver location
  local annotation_key="sriovgpu.harvesterhci.io/custom-driver"
  local node_name="$NODE_NAME"
  local custom_driver=$(kubectl get node "$node_name" -o json | jq -r ".metadata.annotations[\"$annotation_key\"] // empty")

  if [ -n "$custom_driver" ]; then
    echo >&2 "Found custom driver annotation: $annotation_key=$custom_driver"
    driver_location="$custom_driver"
  else
    echo >&2 "No custom driver annotation found. Using default driver location."
  fi

  echo $driver_location
}

# Kernel module type passed to the installer as --kernel-module-type: "open" or
# "proprietary". Empty keeps the installer's default (its recommendation for the
# attached GPUs). The node annotation overrides DRIVER_KERNEL_MODULE_TYPE, so nodes
# with different GPU generations can use different module types. The option needs
# a 560 or newer installer.
get_kernel_module_type() {
  local annotation_key="sriovgpu.harvesterhci.io/kernel-module-type"
  local node_name="$NODE_NAME"
  local module_type=$(kubectl get node "$node_name" -o json | jq -r ".metadata.annotations[\"$annotation_key\"] // empty")

  if [ -n "$module_type" ]; then
    echo >&2 "Found kernel module type annotation: $annotation_key=$module_type"
  else
    module_type="${DRIVER_KERNEL_MODULE_TYPE:-}"
  fi

  case "$module_type" in
    ""|open|proprietary)
      echo "$module_type"
      ;;
    *)
      echo >&2 "Ignoring invalid kernel module type '$module_type' (valid values: open, proprietary)"
      ;;
  esac
}

driver_location=$(get_nvidia_driver_version)
echo "Driver location: $driver_location"
kernel_module_type=$(get_kernel_module_type)
install_nvidia_driver "$driver_location" "$kernel_module_type"

echo "running nvidia vgpud"
create_dev_char_directory
/usr/bin/nvidia-vgpud
/usr/bin/nvidia-vgpu-mgr

echo "driver ready" > /tmp/ready

tail -f /dev/null
