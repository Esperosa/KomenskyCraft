#!/bin/bash
cd "$(dirname "$0")"
EXTRA_CONF='profiler.load = true\nprofiler.report_path = profiler\ninstrument.entity = true\ninstrument.abm = true\ninstrument.lbm = true\ninstrument.global_callback = true\ninstrument.chatcommand = true\nkc_test_profile = true' ./load_run.sh 30 120 2 90 activity prof30_c2
./load_run.sh 30 420 2 90 activity net30_loss2 "delay 60ms 15ms loss 2%"
./load_run.sh 30 300 2 90 activity net30_loss5 "delay 120ms 30ms loss 5%"
echo MATRIX2_DONE
