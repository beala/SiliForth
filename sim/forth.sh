#!/bin/bash
# Workstation check of the Forth compiler against a model of the fabric.
set -eu
mkdir -p build
gcc -O1 -Wall -Wno-unused-function -o build/forth_host sim/forth_host.c
build/forth_host
python3 sim/test_freeze.py
