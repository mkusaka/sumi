.PHONY: bootstrap project build test e2e format format-check lint verify
XC = xcodebuild -project Sumi.xcodeproj -scheme Sumi -destination 'platform=macOS' -derivedDataPath .build -quiet
bootstrap:
	brew install xcodegen swiftformat swiftlint
project:
	xcodegen generate
build: project
	$(XC) -configuration Release build
test: project
	$(XC) test -only-testing:SumiTests
e2e: project
	$(XC) test -only-testing:SumiUITests
format:
	swiftformat Sources Tests
format-check:
	swiftformat --lint Sources Tests
lint:
	swiftlint lint --strict Sources Tests
verify: format-check lint build
	$(XC) test
