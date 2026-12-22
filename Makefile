THEOS ?= /opt/theos
ARCHS = armv7
TARGET = iphone:clang:6.1:5.1

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = reMTA
reMTA_FILES = Sources/main.m Sources/RMPlatformUI.m Sources/RMAppDelegate.m Sources/RMMoreViewController.m Sources/RMSubwayViewController.m Sources/RMGTFSRealtime.c \
	Sources/RMSubwayStation.m Sources/RMLiveSubwayFeed.m Sources/RMRouteBulletsView.m \
	Sources/RMStationDetailsViewController.m Sources/RMStationListCell.m Sources/RMStationSearchViewController.m \
	Sources/RMSubwayJourney.m Sources/RMSubwayJourneyViewController.m Sources/RMTransitMap.m Sources/RMTransitMapView.m Sources/RMTransitRouteView.m \
	Sources/RMSubwayLinesViewController.m Sources/RMPlaceholderViewController.m \
	Sources/RMSubwayAlerts.m Sources/RMSubwayAlertViewController.m Sources/RMStatusViewController.m Sources/RMRouteFavorites.m \
	Sources/RMBusRoutes.m Sources/RMBusTime.m Sources/RMBusViewController.m Sources/RMMapLocation.m \
	Sources/RMBusNearbyPanel.m
reMTA_FRAMEWORKS = UIKit Foundation MapKit CoreLocation CoreGraphics CoreText QuartzCore GLKit OpenGLES
reMTA_CFLAGS = -fobjc-arc -Wall -Wextra -Werror=unguarded-availability
reMTA_LDFLAGS = -Wl,-dead_strip

include $(THEOS_MAKE_PATH)/application.mk

.PHONY: ipa
ipa: stage
	python3 package_ipa.py "$(THEOS_STAGING_DIR)/Applications/reMTA.app" reMTA.ipa
