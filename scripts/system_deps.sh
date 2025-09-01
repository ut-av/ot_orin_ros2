#!/bin/bash

# update time
systemctl restart systemd-timesyncd.service

# Install the linux dependencies.
sudo apt-get update
sudo apt-get install -y \
    build-essential \
    cmake \
    git \
    libeigen3-dev \
    libflann-dev \
    python3-dev \
    python3-pip \
    python3-setuptools \
    python3-wheel \
    python3-venv \
    python3-pil \
    tmux \
    vim \
    wget \
    curl \
    git \
    htop \
    conky \
    tmuxinator \
    netplan.io

# Wireguard build deps
sudo apt-get install -y libmnl-dev pkg-config libmnl-dev libelf-dev