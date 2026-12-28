.PHONY: bootstrap project build test e2e format format-check lint public-check verify
SWIFT_DIRS = Sources Tests DeviceTests Benchmarks Packages/SumiCore/Sources Packages/SumiCore/Tests
XC = xcodebuild -project Sumi.xcodeproj -scheme Sumi -destination 'platform=macOS' -derivedDataPath .build -quiet
bootstrap:
	brew install xcodegen swiftformat swiftlint
project:
	xcodegen generate
build: project
	$(XC) -configuration Release build
test: project
	$(XC) test -parallel-testing-enabled NO -only-testing:SumiTests
e2e: project
	$(XC) test -parallel-testing-enabled NO -only-testing:SumiUITests
format:
	swiftformat $(SWIFT_DIRS)
format-check:
	swiftformat $(SWIFT_DIRS) --lint
lint:
	swiftlint lint --strict $(SWIFT_DIRS)
public-check:
	python3 Scripts/public-check.py
verify: public-check format-check lint build suites

.PHONY: suites
suites: project
	swift test --package-path Packages/SumiCore
	rm -rf .build/Verify.xcresult
	$(filter-out -quiet,$(XC)) test -parallel-testing-enabled NO -resultBundlePath .build/Verify.xcresult
	python3 Scripts/check-tests.py .build/Verify.xcresult

.PHONY: e2e-device
e2e-device:
	bash Scripts/test-device.sh

.PHONY: benchmarks
benchmarks: project
	rm -rf .build/Benchmarks.xcresult
	xcodebuild -project Sumi.xcodeproj -scheme SumiBenchmarks -destination 'platform=macOS' -derivedDataPath .build test -parallel-testing-enabled NO -resultBundlePath .build/Benchmarks.xcresult
	python3 Scripts/check-tests.py .build/Benchmarks.xcresult Benchmarks
