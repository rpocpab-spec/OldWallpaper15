# BackTo13 0.0.2
export TARGET = iphone:clang:latest:16.0
export ARCHS = arm64 arm64e
export THEOS_PACKAGE_SCHEME = rootless
INSTALL_TARGET_PROCESSES = SpringBoard Preferences

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = OldWallpaper15
OldWallpaper15_FILES = Tweak.x Diag.x SpringBoard.x Preview.x Effects.x Appearance.x Notifications.x Shade.x Player.x HideApps.x StatusIcons.x Names.x Search.x Camera.x Phone.x Safari.x CC13.x
OldWallpaper15_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
OldWallpaper15_FRAMEWORKS = UIKit PhotosUI CoreGraphics Photos CoreText QuartzCore AVFoundation CoreMedia MediaPlayer SpriteKit CoreMotion

include $(THEOS_MAKE_PATH)/tweak.mk
