# Changelog

## 0.1.0 (December 23 2026)

The first release. Recurring jobs are still to come.

* An ActiveJob adapter for Tuber, with its options on every job class.
* `bin/jobs` works the jobs, as `config/tuber.rb` says. `bin/rails generate tuber:install`
  writes both.
* A job with steps stops at its next checkpoint when the worker is told to stop.
* `perform_later` waits about 10 seconds for a Tuber that's away, so jobs queued while it
  restarts aren't lost. In a longer outage it then raises at once.
* Tuber is at `localhost:11300`, unless `TUBER_URL` or the app says otherwise.
* `TuberRails::WorkerConfig#queues`, for an app to test that every job's queue is worked.
