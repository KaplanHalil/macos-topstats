VERSION ?= 1.0.0
APP := build/TopStats.app

.PHONY: app run install snapshot zip clean

app:
	VERSION=$(VERSION) scripts/build-app.sh

run: app
	-pkill -x TopStats
	open $(APP)

install: app
	-pkill -x TopStats
	rm -rf /Applications/TopStats.app
	cp -R $(APP) /Applications/
	open /Applications/TopStats.app

snapshot:
	swift build -c release
	$$(swift build -c release --show-bin-path)/TopStats --snapshot build/snapshots

zip: app
	cd build && ditto -c -k --keepParent TopStats.app TopStats-$(VERSION).zip

clean:
	rm -rf .build build
