#
# The feeds' addresses and signing key, as a package.
#
# Every device that should follow our packages needs the same files: the public
# half of the key under /etc/apk/keys, and one .list per feed naming the tree
# for its channel, release and architecture. Since 2026-10-04 there are two
# feeds — openwrt-repo (the modem stack) and openwrt-addon-feed (apman,
# snapcast-mptcp/homesync, the wpad variants, nsca-ng, usb-relay-hid, the lua
# bindings) — signed with the SAME key, so the one key covers both. Putting all
# that in by hand is four commands that have to be got right per device and are
# then never touched again — which is how a fleet ends up pointing at a URL that
# moved two years ago.
#
# As a package they are maintained the way everything else is: install it once,
# by name, from the tree it describes, untrusted —
#
#     apk --allow-untrusted \
#         -X https://ddimension.github.io/openwrt-repo/stable/<release>/<arch>/packages.adb \
#         add ddimension-feed
#
# — and from then on `apk upgrade` carries any change to the address or the key
# along with it. --allow-untrusted is the one moment where trust is
# established; after it the feed is signed and nothing needs it again.
#
# By name, not from a downloaded file. `apk add ./ddimension-feed-*.apk` puts
# the package into /etc/apk/world pinned to that file's checksum
# (ddimension-feed><Q1...>), and apk never upgrades a pinned package — the one
# thing this package is for would silently not happen. That was the documented
# install up to r2; such a device lifts the pin with `apk add ddimension-feed`.
#
# Channels. The site carries two: stable (releases, built from the stable
# branch) and main (development, built from main). Which one the .list names is
# decided at build time by DDIMENSION_FEED_CHANNEL. The build workflow sets it
# from the branch it builds, so the package in each tree points at that very
# tree. Unset means stable: a package built anywhere else should lead to
# releases, not to development. A device changes channel by installing this
# package from the other channel's tree the same way (README.md, "On the
# device").
#
# None of the installed files is a conffile, and that is deliberate. A conffile is
# kept across upgrades, which is right for something the operator owns and
# wrong for this: an address that cannot be corrected by an update is exactly
# the problem the package exists to solve. Anyone who wants a different feed
# should add their own .list next to ours rather than edit one of them — apk
# reads every file in repositories.d.
#
# The tree is chosen at build time, not on the device. It has to match the
# directory the site publishes under, and all three parts of that come from the
# build: the channel from the branch, the architecture from what this package
# was built for, and the release from its version. A package from the
# openwrt-25.12 tree therefore points at openwrt-25.12 and cannot silently point
# somewhere else. After upgrading a device to a new OpenWrt release, install
# this package again from that release's tree — its .list still names the old
# one, which is visible rather than quiet, because apk update then says so.
#
# No postinst. It used to run `apk update` so the feed would be usable at once,
# and that could never work: a package script runs while the installing apk
# holds the database lock, and `apk update` needs that lock (it opens the
# database for writing) — so it failed every time and printed "run it by
# hand". The documented install runs `apk update` itself.
#
# apk only. The usign key under keys/ is for opkg-based releases (<= 24.10),
# and those are no longer built; a package installing an /etc/opkg key on a
# system that has no opkg would be tidy-looking clutter.
#

include $(TOPDIR)/rules.mk
include $(INCLUDE_DIR)/version.mk

PKG_NAME:=ddimension-feed
PKG_VERSION:=1
# 2: 1 never reached a device — it declared a dependency on apk-mbedtls and
# that broke the build before any package came out of it.
# 3: the channel is part of the address (stable/… or main/…). The pre-channel
# path mirrors stable, so every device still on it moves to stable/ with this.
# 4: two feeds. The add-on packages (apman, snapcast-mptcp/homesync, the wpad
# variants, nsca-ng, usb-relay-hid, the lua bindings) live in
# ddimension/openwrt-addon-feed since 2026-10-04, published on its own site and
# signed with the same key — so this package writes a second .list and the one
# key keeps covering both. A device that upgrades to r4 follows both feeds
# without any further step.
PKG_RELEASE:=1
PKG_LICENSE:=GPL-2.0-only
PKG_MAINTAINER:=Andre Valentin <avalentin@marcant.net>
# The two environment knobs decide what the package contains, so they belong
# in its rebuild stamp: a build tree reused with another channel (a kept
# scripts/local-build.sh volume) would otherwise ship the old URL unchanged.
PKG_CONFIG_DEPENDS += DDIMENSION_FEED_CHANNEL DDIMENSION_FEED_RELEASE

include $(INCLUDE_DIR)/package.mk

FEED_BASE:=https://ddimension.github.io/openwrt-repo
# The second feed: same channels, releases and architectures, same signing key,
# its own site (ddimension/openwrt-addon-feed).
ADDON_BASE:=https://ddimension.github.io/openwrt-addon-feed

define Package/ddimension-feed
  SECTION:=base
  CATEGORY:=Base system
  TITLE:=ddimension package feeds: addresses and signing key
  URL:=https://github.com/ddimension/openwrt-repo
  # No DEPENDS. Depending on apk-mbedtls looked careful and was wrong twice
  # over: a package that installs into /etc/apk is installed *by* apk, so apk
  # is present by construction — OpenWrt packages do not declare the package
  # manager any more than they declare libc's existence. And declaring it drags
  # apk itself into the build, where the SDK cannot produce it:
  #
  #   ERROR: package/feeds/base/apk failed to build (build variant: mbedtls)
  #
  # which took the whole x86_64 leg of the feed build down.
endef

define Package/ddimension-feed/description
  Points apk at the ddimension package feeds and installs the public key their
  indexes are signed with.

  Install it once by name from the modem feed, with --allow-untrusted; after
  that both feeds are trusted and every further change to an address or to the
  key arrives as an ordinary upgrade.

  The two .list files it writes name the trees for the channel (stable or
  main), release and architecture this package was built for: the modem feed
  and the add-on feed, both signed with the key installed here. None of the
  files is a conffile: an address that an update cannot correct is the problem
  this package exists to avoid. To follow a further feed, add another file in
  /etc/apk/repositories.d rather than editing these.
endef

Build/Configure:=

# The directory on the site, worked out from the build rather than written down
# in two places that can drift apart.
#
# Getting this wrong is worse than failing to build: the package would install
# happily and point at a tree that does not exist, and the device would say
# nothing until somebody ran apk update by hand. So the cases are handled
# explicitly and the result is printed, where CI keeps it.
#
# The channel is checked here, in the recipe, and not with $(error) at parse
# time: a Makefile that errors while the feed is scanned does not fail the
# build, the package just vanishes from it ("No feed for package").
#
# VERSION_NUMBER on a branch build is not what it looks like. Measured in a
# 25.12 buildroot: it is "25.12-SNAPSHOT", not "SNAPSHOT" — include/version.mk
# falls back to "<branch>-SNAPSHOT" when CONFIG_VERSION_NUMBER is unset. Naive
# splitting on the first dot turns that into "openwrt-25.12-SNAPSHOT". The
# suffix therefore comes off first, and what is left decides:
#
#     25.12.5          -> openwrt-25.12    a release
#     25.12-SNAPSHOT   -> openwrt-25.12    the 25.12 branch
#     SNAPSHOT         -> snapshot         master
#
# which are exactly the names the build workflow publishes under. Override with
# DDIMENSION_FEED_RELEASE for the day that stops being true.
define Build/Compile
	channel="$$$${DDIMENSION_FEED_CHANNEL:-stable}"; \
	case "$$$$channel" in \
		main|stable) ;; \
		*) echo "ddimension-feed: DDIMENSION_FEED_CHANNEL must be main or stable, not '$$$$channel'" >&2; \
		   exit 1 ;; \
	esac; \
	release='$(VERSION_NUMBER)'; \
	base="$$$${release%%-SNAPSHOT}"; \
	base="$$$${base%%SNAPSHOT}"; \
	case "$$$$base" in \
		[0-9]*.[0-9]*) dir="openwrt-$$$$(echo "$$$$base" | cut -d. -f1,2)" ;; \
		*)             dir="snapshot" ;; \
	esac; \
	dir="$$$${DDIMENSION_FEED_RELEASE:-$$$$dir}"; \
	echo "$(FEED_BASE)/$$$$channel/$$$$dir/$(ARCH_PACKAGES)/packages.adb" \
		> $(PKG_BUILD_DIR)/ddimension.list; \
	echo "$(ADDON_BASE)/$$$$channel/$$$$dir/$(ARCH_PACKAGES)/packages.adb" \
		> $(PKG_BUILD_DIR)/ddimension-addon.list; \
	echo "ddimension-feed: channel '$$$$channel', version '$$$$release' -> $$$$(cat $(PKG_BUILD_DIR)/ddimension.list)"; \
	echo "ddimension-feed: add-on feed -> $$$$(cat $(PKG_BUILD_DIR)/ddimension-addon.list)"
endef

define Package/ddimension-feed/install
	$(INSTALL_DIR) $(1)/etc/apk/keys
	$(INSTALL_DIR) $(1)/etc/apk/repositories.d
	$(INSTALL_DATA) ./files/ddimension.pem $(1)/etc/apk/keys/ddimension.pem
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/ddimension.list $(1)/etc/apk/repositories.d/ddimension.list
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/ddimension-addon.list $(1)/etc/apk/repositories.d/ddimension-addon.list
endef

$(eval $(call BuildPackage,ddimension-feed))
