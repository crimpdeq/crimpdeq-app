.PHONY: help install clean build dev dev-server serve check

help: ## Show this help message
	@echo "Available commands:"
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-15s\033[0m %s\n", $$1, $$2}'

install: ## Install dependencies and generate code
	flutter pub get
	dart run build_runner build --delete-conflicting-outputs

clean: ## Clean build files
	flutter clean
	rm -rf build/ dist/

build: clean ## Build the web app into dist/, as the release publishes it
	flutter build web --release --output=dist

dev: ## Run in Chrome
	flutter run -d chrome --web-port 8080

dev-server: ## Run on a web server
	flutter run -d web-server --web-port 8080

serve: build ## Build the web app and serve it on http://localhost:8000
	cd dist && python3 -m http.server 8000

check: ## Show the Flutter and Dart versions
	flutter --version
	dart --version
