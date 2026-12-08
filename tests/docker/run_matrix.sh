#!/bin/bash
cd "$(dirname "$0")"
./load_run.sh 30 600 2 90 activity act30_c2
./load_run.sh 30 600 1 90 activity act30_c1
./load_run.sh 30 420 1 90 game game30_c1
./load_run.sh 30 420 2 90 activity net30_loss2 "delay 60ms 15ms loss 2%"
./load_run.sh 30 300 2 90 activity net30_loss5 "delay 120ms 30ms loss 5%"
echo MATRIX_DONE
