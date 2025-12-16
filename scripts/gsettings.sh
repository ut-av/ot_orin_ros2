#!/bin/bash

set -e
set -x

# Disable screen lock
gsettings set org.gnome.desktop.session idle-delay 0
gsettings set org.gnome.desktop.screensaver lock-enabled false
# Black background
gsettings set org.gnome.desktop.background picture-uri ""
gsettings set org.gnome.desktop.background picture-uri-dark ""
gsettings set org.gnome.desktop.background primary-color '#000000'
# Set favorites
gsettings set org.gnome.shell favorite-apps "['car.desktop', 'org.gnome.Nautilus.desktop', 'org.gnome.Terminal.desktop', 'shutdown.desktop']"
# Disable notifications
gsettings set org.gnome.desktop.notifications show-banners false
# Disable update notifications
gsettings set com.ubuntu.update-notifier no-show-notifications true

# Setup tmux as the orin user
echo 'set -g mouse on' > /home/orin/.tmux.conf