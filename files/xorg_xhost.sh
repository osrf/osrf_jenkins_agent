#!/bin/sh -e
# ExecStartPost of xorg.service: let the users that run the builds connect
# to :0. Xorg runs with -noreset, so the list lasts as long as the server.

# Xorg is still starting when this runs: wait up to 30 s for it.
for i in $(seq 150); do
  xhost +si:localuser:root > /dev/null 2>&1 && break
  sleep 0.2
done

xhost +si:localuser:root
xhost +si:localuser:jenkins
xhost +si:localuser:ubuntu  # for using with ros_buildfarm code
