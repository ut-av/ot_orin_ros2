# One-Tenth Orin ROS2 System Setup

To run the idempotent setup on a given host:

```bash
./scripts/remote_setup.sh <hostname> [<ssh_target>] [<ssh_user>]
```

Typically, the first run, connected via USB would be:

```bash
./scripts/remote_setup.sh orin01
```

Where `orin01` is the hostname you want to assign to the Orin device. The optional `ssh_target` defaults to `orin`, which is the default hostname when connected via USB. The optional `ssh_user` defaults to `orin`, which is the default user on the Orin device.

Then, on later runs for configuration updates, run:

```bash
./scripts/remote_setup.sh orin01 <ip_address>
```

Where `<ip_address>` is the IP address assigned to the Orin device on your network, displayed on the car's screen.
```