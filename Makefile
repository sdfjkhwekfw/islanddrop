DEBUG = 0
FINALPACKAGE = 1

ARCHS = arm64 arm64e

include IslandDrop_Build.mk
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = IslandDrop
IslandDrop_FILES = $(wildcard Hooks/*.xm)
IslandDrop_CFLAGS = -fobjc-arc -I./Headers -I./Sources
IslandDrop_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
IslandDrop_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk
