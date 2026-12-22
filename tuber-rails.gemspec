# frozen_string_literal: true

require_relative "lib/tuber_rails/version"

Gem::Specification.new do |spec|
  spec.name = "tuber-rails"
  spec.version = TuberRails::VERSION
  spec.authors = ["Dan Milne"]
  spec.summary = "ActiveJob on the Tuber job queue server."
  spec.description = "Runs a Rails app's jobs on Tuber: an ActiveJob adapter, with Tuber's unique jobs, " \
    "concurrency and rate limits and job groups as options on a job."
  spec.homepage = "https://github.com/tuberq/tuber-rails"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.metadata = {
    "source_code_uri" => spec.homepage,
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "rubygems_mfa_required" => "true"
  }
  spec.files = Dir["lib/**/*.rb", "README.md", "CHANGELOG.md", "LICENSE.txt"]

  spec.add_dependency "activejob", ">= 8.0"
  spec.add_dependency "railties", ">= 8.0"
  # Needs Tuber.current_job, which is after 0.23.0. Make this ">= 0.24" once
  # that's released, and before this gem is.
  spec.add_dependency "tuber", ">= 0.23"
end
