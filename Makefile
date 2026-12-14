# Prefer Homebrew Ruby over the system Ruby shipped with macOS.
export PATH := /opt/homebrew/opt/ruby/bin:/usr/local/opt/ruby/bin:$(PATH)
export BUNDLE_PATH := $(HOME)/Library/Caches/Ainsi/fastlane
export BUNDLE_FROZEN := true
export FASTLANE_OPT_OUT := 1
export FASTLANE_SKIP_UPDATE_CHECK := 1

.PHONY: help beta-setup beta-test beta-status beta-dry-run beta beta-resume beta-bg

help:
	@echo 'make beta-status | beta-dry-run | beta-test | beta | beta-bg | beta-resume'

beta-setup:
	@bundle check >/dev/null 2>&1 || bundle install --jobs 4 --retry 2

beta-test: beta-setup
	@/usr/bin/env bundle exec ruby Scripts/beta-test.rb

beta-status beta-dry-run beta beta-resume: beta-setup
	@/usr/bin/env bundle exec ruby Scripts/beta.rb $@

beta-bg: beta-setup
	@umask 077; dir="$$HOME/Library/Logs/Ainsi/TestFlight"; mkdir -p "$$dir" && \
	log=$$(mktemp "$$dir/run.XXXXXX") || exit 1; \
	nohup bundle exec ruby Scripts/beta.rb beta >"$$log" 2>&1 </dev/null & \
	echo "Started process $$!. Follow the release with tail -f \"$$log\"."
