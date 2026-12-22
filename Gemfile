# frozen_string_literal: true

source "https://rubygems.org"

gemspec

# Until tuber 0.24.0 is released: the `worker` branch of tuber-ruby.
gem "tuber", path: ENV.fetch("TUBER_RUBY", "../worktrees/tuber-ruby-worker")

# RAILS_VERSION=8.0 tests on that one.
rails = ENV["RAILS_VERSION"]
gem "activejob", *("~> #{rails}.0" if rails)
gem "activerecord", *("~> #{rails}.0" if rails)
gem "railties", *("~> #{rails}.0" if rails)

gem "minitest"
gem "rake"
gem "sqlite3"
gem "standard", require: false
