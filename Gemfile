# frozen_string_literal: true

source "https://rubygems.org"

gemspec

# TUBER_RUBY=../tuber-ruby tests with a checkout of the tuber gem.
gem "tuber", path: ENV["TUBER_RUBY"] if ENV["TUBER_RUBY"]

# RAILS_VERSION=8.0 tests on that one.
rails = ENV["RAILS_VERSION"]
gem "activejob", *("~> #{rails}.0" if rails)
gem "activerecord", *("~> #{rails}.0" if rails)
gem "railties", *("~> #{rails}.0" if rails)

gem "minitest"
gem "rake"
gem "sqlite3"
gem "standard", require: false
