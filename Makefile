# zacOS build entry points. Every stage is cached by the scripts themselves
# (content hashes), so the targets are phony and cheap to re-run.
#
#   make iso PROFILE=dev BROWSER=falkon COMPRESS=fast
#   make test-boot PROFILE=dev            (BIOS + UEFI self-test in QEMU)
#
# Variables (PLAN.md 4.7): PROFILE=full|dev  BROWSER=firefox|falkon
# COMPRESS=max|fast  ZACOS_BUILD_DIR=/abs/path  ZACOS_MIRROR=http://...
# TEST_ARGS="--mode uefi-sb --media usb ..." is passed to tests/boot-qemu.sh.

SHELL := /bin/bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := help

PROFILE  ?= full
BROWSER  ?= firefox
COMPRESS ?= max
TEST_ARGS ?=
export PROFILE BROWSER COMPRESS
# Optional overrides are passed through only when set.
ifdef ZACOS_BUILD_DIR
export ZACOS_BUILD_DIR
endif
ifdef ZACOS_MIRROR
export ZACOS_MIRROR
endif

.PHONY: help all base tools system debs rootfs iso test-boot shots lint clean distclean

help:
	@sed -n '2,10p' Makefile | sed 's/^# \{0,1\}//'
	@echo "Targets: iso debs rootfs test-boot shots lint clean distclean"

all: iso

base:
	scripts/10-base.sh

tools: base
	scripts/15-tools.sh

system: base
	scripts/20-system.sh

debs:
	scripts/30-debs.sh

rootfs: system debs
	scripts/40-rootfs.sh

iso: rootfs tools
	scripts/50-iso.sh

test-boot:
	tests/boot-qemu.sh $(TEST_ARGS)

# In M1 the screenshots are taken by the boot test (GRUB, boot, final console);
# M2 adds desktop screenshots here.
shots: test-boot

lint:
	tests/lint.sh

# clean keeps build/cache (downloaded .debs); distclean removes everything.
clean:
	scripts/clean.sh

distclean:
	scripts/clean.sh --all
