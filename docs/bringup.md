# Bringup: flashing a new car

This covers flashing a new car's Jetson Orin Nano with JetPack 7.2.1. After
the flash, [scripts/bootstrap.sh](../README.md) sets up everything else.

## Host machine setup

Flashing needs an x86 Ubuntu machine with NVIDIA's SDK Manager.

- Install SDK Manager:
```
wget https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2404/x86_64/cuda-keyring_1.1-1_all.deb
sudo dpkg -i cuda-keyring_1.1-1_all.deb
sudo apt-get update
sudo apt-get -y install sdkmanager
```

- Install python-is-python3 and jq:
```
sudo apt install -y python-is-python3 jq
```

- Disable the firewall, which blocks the flashing tools:
```
sudo ufw disable
```

- If you don't have an SSH key yet, make one. `remote_setup.sh` copies it to the car:
```
ssh-keygen -t ed25519
```

## Flashing

- Connect a jumper between FC_REC and GND (force recovery mode).

- Connect the USB-C port to the host machine.

- Start SDK Manager on the host machine:
```
sdkmanager &
```

- Insert the SD card or NVMe disk into the Jetson.

- Plug the round power plug into the Jetson.

- Configure the flash in SDK Manager:
  - Step 1:
    - Target hardware: Jetson Orin Nano [8GB developer kit]
    - JetPack 7.2.1 (the whole fleet has to be on the same JetPack; see
      [JetPack](../README.md#jetpack) in the README)
    - DeepStream
    - GXF Runtime
  - Step 2:
    - Check all the boxes, including Jetson Platform Services
    - Accept the terms of service
  - Step 3:
    - Choose Pre-Config
    - Username: `utavXX`, the car's two-digit number (car 1 is `utav01`)
    - Password: `orin`
    - Choose the storage
    - Click Flash

- Once the flash finishes, the Jetson boots. Log in on its desktop, then click
  "Continue" in SDK Manager so it installs JetPack's SDK components.

- SDK Manager may report an error at this point, such as no internet
  connection, because the Jetson isn't on a network yet. Put it on Wi-Fi from
  the host machine, over the USB-C cable. Run this from this repo:
```
./scripts/remote_setup.sh utav01 -- --only system
```
  Then click "Retry" in SDK Manager, and "Finish and Exit" when it's done.

- Remove the FC_REC jumper.

## Next: set up the car

Run the whole setup, from this machine over USB:
```
./scripts/remote_setup.sh utav01
```
Or, now that the car is on Wi-Fi, run it on the car itself (see the
[README](../README.md)). To find its Wi-Fi address, run
`ssh utav01@192.168.55.1 hostname -I`.
