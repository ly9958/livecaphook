TARGET := iphone:clang:latest:15.0
ARCHS = arm64
include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = livecaphook
livecaphook_FILES = Tweak.x
livecaphook_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-error
livecaphook_FRAMEWORKS = UIKit Foundation
livecaphook_INSTALL_PATH = /usr/lib
include $(THEOS_MAKE_PATH)/library.mk
