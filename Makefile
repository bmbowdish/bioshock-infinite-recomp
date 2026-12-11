# The mac32 recompiler and runtime come from Recomp-Framework, a git submodule at ./framework.
FW        = $(CURDIR)/framework
GAME_BIN  = orig.bin
TEXT_LO   = 2cd0
TEXT_HI   = 13ec120
GEN_DIR   = gen2
HLE       = game/hle.txt
APP_NAME  = BioShock3
GAME_SRC  = game/game32.c
# The framework keeps these off by default; this port was built and tested with them on.
# x86 store ordering for guest loads and stores (rt.h).
EXTRA_CFLAGS += -DRT_TSO=1
# Movie audio through FFmpeg, as before: on when pkg-config finds it, otherwise the movies play silent and black.
# scripts/bundle.sh copies FFmpeg's dylibs into the app.
FFMPEG ?= $(if $(shell pkg-config --exists libavcodec libavformat libavutil 2>/dev/null && echo y),1,0)
include $(FW)/mac32/mac32.mk
