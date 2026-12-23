# Changelog

## Unreleased

* An ActiveJob adapter for Tuber, with its options on every job class.
* `bin/jobs` works the jobs, as `config/tuber.rb` says. `bin/rails generate tuber:install`
  writes both.
* A job with steps stops at its next checkpoint when the worker is told to stop.
