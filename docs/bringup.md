# Bringup

This document describes the steps to bringup the Jetson Orin Nano from first firmware flashing to a complete Linux environment.

## Host Machine Setup

> Start by setting up the host machine to be able to flash the Jetson Orin Nano.

- Install SDK Manager via apt:
```
wget https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2204/x86_64/cuda-keyring_1.1-1_all.deb
sudo dpkg -i cuda-keyring_1.1-1_all.deb
sudo apt-get update
sudo apt-get -y install sdkmanager
```

- Install python-is-python3:
```
sudo apt install -y python-is-python3
```

- Install jq:
```
sudo apt install -y jq
```

- Disable UFW:
```
sudo ufw down
```

- Generate an SSH key for the host computer.
```
ssh-keygen -t rsa -b 4096 -f ~/.ssh/id_rsa -N ""
```

- Configure SSH for the Jetson Orin.
```
tee $HOME/.ssh/config <<EOF
Host orin
  ForwardAgent yes
  HostName 192.168.55.1
  User amrl_user
  IdentityFile ~/.ssh/id_rsa
EOF
```

## Flashing Orin Firmware

- Connect a Jumper between FC_RED and GND.

- Connect USB-C to host computer.

- Start SDK Manager on host computer.
```
sdkmanager &
```

- Insert SDCard or NVME Disk into the Jetson Orin.

- Plug the circular power plug into the Jetson Orin.

- Configure Jetson Orin Software with sdkmanager  :
  - Step 1:
    - Target Hardware Orin Nano [8GB developer Kit]
    - JetPack 6.2.1
    - DeepStream
    - GXF Runtime
  - Step 2:
    - Click all checkboxes, including Jetson Platform Services
    - Accept terms of service
  - Step 3:
    - Choose Pre-Config
    - Username: amrl_user
    - Password: amrl_user
    - Choose storage
    - Click Flash

- Once the initial flash completes, the board will boot. Login to the desktop once the Orin has booted and let the SDK Manager install the necessary packages by clicking “Continue”.

- At this point, the SDK Manager may be complaining that there was an error, such as no internet connection. This is because the Jetson Orin is not connected to the internet. Run the Linux Setup next then hit continue after the machine is configured.

## Linux Setup

> Now we will set up the Linux environment on the Jetson Orin.

- Keep the USB-C connected to the host computer, this provides a network connection to the Jetson Orin that we can use to SSH from the host computer into the Jetson Orin and set up the Linux environment.

- SSH into the Jetson Orin from the host computer.
```
ssh orin
```

> The first time you SSH into the Jetson Orin, you will be prompted to accept the SSH key and be required to enter the password "amrl_user". Subsequent logins should be automatic as we'll copy the ssh key to the Jetson Orin.

- Run the bootstrap script, be sure to replace "orin12" with the name of the Jetson Orin.
```
./scripts/remote_setup.sh orin12
```

- Once the bootstrap script completes, it should be connected to the internet and you can click retry in the SDK Manager. Once it is done you can click "Finish and Exit" to complete the Linux Setup.

- You can now SSH into the Jetson Orin from another networked computer. In order to add your SSH key to the Jetson Orin, run the following command on the host computer, replace `orin12` with the name of the Jetson Orin:

```
ssh-copy-id orin12
```

Then you can run `ssh orin12` to login to the Jetson Orin.


## Linux Dependencies

- Install the linux dependencies.