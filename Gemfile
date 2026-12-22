# frozen_string_literal: true

source "https://rubygems.org"

gemspec

# Until tuber 0.24.0 is released: the branch that has Tuber::Worker, or your own
# checkout with TUBER_RUBY=../tuber-ruby.
if (checkout = ENV["TUBER_RUBY"])
  gem "tuber", path: checkout
else
  gem "tuber", git: "https://github.com/tuberq/tuber-ruby.git", branch: "worker"
end

# RAILS_VERSION=8.0 tests on that one.
rails = ENV["RAILS_VERSION"]
gem "activejob", *("~> #{rails}.0" if rails)
gem "activerecord", *("~> #{rails}.0" if rails)
gem "railties", *("~> #{rails}.0" if rails)

gem "minitest"
gem "rake"
gem "sqlite3"
gem "standard", require: false
