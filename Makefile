SWIFT = swiftc -module-cache-path .build/cache
SOURCES = $(wildcard Sources/*.swift)

.PHONY: build test install uninstall top history
build: .build/ssd-monitor

.build/ssd-monitor: $(SOURCES) Info.plist Makefile
	mkdir -p ".build/SSD Monitor.app/Contents/MacOS"
	cp Info.plist ".build/SSD Monitor.app/Contents/"
	$(SWIFT) -O $(SOURCES) -o ".build/SSD Monitor.app/Contents/MacOS/ssd-monitor"
	codesign --force --sign - ".build/SSD Monitor.app"
	ln -sf "SSD Monitor.app/Contents/MacOS/ssd-monitor" $@

test: build
	$(SWIFT) Sources/Monitor.swift Sources/Details.swift Sources/SystemProcess.swift Tests/main.swift -o .build/tests
	.build/tests
	.build/ssd-monitor check "30=2,60=4"
	! .build/ssd-monitor check "0=1"

install: build
	./agent.sh install

uninstall:
	./agent.sh uninstall

top: build
	.build/ssd-monitor top

history: build
	.build/ssd-monitor history
