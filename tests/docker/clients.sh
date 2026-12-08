#!/bin/bash
# Spustí N nativních klientů Luanti (bez vykreslování) a drží je připojené. Použití: clients.sh N SERVER STAGGER
N=$1; SRV=$2; GAP=${3:-4}; VIEW=${4:-30}
for i in $(seq 1 $N); do
  D=/tmp/bot$i; mkdir -p $D
  cat > $D/c.conf <<C
video_driver = null
fps_max = 10
fps_max_unfocused = 10
viewing_range = $VIEW
enable_sound = false
enable_minimap = false
enable_clouds = false
enable_particles = false
enable_shaders = false
enable_post_processing = false
antialiasing = none
enable_dynamic_shadows = false
enable_waving_water = false
enable_waving_leaves = false
enable_waving_plants = false
smooth_lighting = false
mouse_sensitivity = 0.2
language = en
C
  ( while true; do
      HOME=$D xvfb-run -a /opt/l/bin/luanti --config $D/c.conf --go --name Bot$i --password heslo1234 --address $SRV --port 30000 > $D/out.log 2>&1
      sleep 5
    done ) &
  sleep $GAP
done
wait
