# tuber-rails

Runs a Rails app's jobs on [Tuber](https://github.com/tuberq/tuber): an ActiveJob
adapter, with Tuber's unique jobs, concurrency and rate limits, and job groups as options
on a job.

**Not released yet.** It needs `Tuber::Worker` and `Tuber.current_job`, which come in
version 0.24.0 of the [tuber gem](https://github.com/tuberq/tuber-ruby). Still to come
are the worker command, continuations' `stopping?` and recurring jobs.

It needs Rails 8.0, Ruby 3.2 and Tuber 0.33.0, or later.

## Setup

```ruby
# Gemfile
gem "tuber-rails"

# config/environments/production.rb
config.active_job.queue_adapter = :tuber
```

The server's address is in `TUBER_URL`, or `Tuber.configuration.tuber_url`. Each queue is
a tube of the same name.

Until there's a command for it, run the jobs with a script:

```ruby
# bin/jobs
require_relative "../config/environment"

worker = Tuber::Worker.new
worker.lane(tubes: { "default" => 10, "mailers" => 5 }, threads: 3) { |job| TuberRails.perform(job) }
worker.run
```

A lane without `TuberRails.perform` can work anything else, in batches too. See
[running a worker](https://github.com/tuberq/tuber-ruby#running-a-worker).

## Options

```ruby
class ImportRowJob < ApplicationJob
  tuber idempotency: ->(row) { "row-#{row.id}" },
        concurrency: ->(row) { "account-#{row.account_id}" }, concurrency_limit: 3,
        rate: "supplier-api"
end

rows.each { |row| ImportRowJob.set(group: "import-7").perform_later(row) }
SummaryJob.set(after: "import-7").perform_later
```

`tuber` sets them for a class and those below it, and `set` for one job, which wins. A
lambda is given the job's arguments. Every job class has them, mailers' included.

| Option | |
|---|---|
| `idempotency:` | A key only one job in the queue can have. Another isn't queued: its `tuber_deduplicated?` is true, and its `provider_job_id` is the first one's |
| `idempotency_ttl:` | Keeps the key for this long after the job is done |
| `idempotency_until: :reserved` | Keeps it only until the job starts, so that a change made while it runs queues another |
| `concurrency:`, `concurrency_limit:` | A key whose jobs don't run at once, or only so many |
| `rate:` | A key whose jobs are spaced out, as [`Tuber::Rates`](https://github.com/tuberq/tuber-ruby#rate-keys-tuber-0240) sets |
| `group:`, `after:` | Puts the job in a group, or holds it until a group's jobs are done |
| `ttr:` | Seconds a worker can be silent before its job goes to another. Not how long the job may take |

## What to expect

- **A job is put when its transaction commits**, as Tuber isn't part of it. Turn that off
  for a job class with `self.enqueue_after_transaction_commit = false`.
- **`perform_later` raises if Tuber can't take the job**, and doesn't return false.
- **An error that `retry_on` and `discard_on` don't handle buries the job**, to look at
  and kick.
- **A job can run twice**, as when a worker is killed, or a put's reply is lost and it's
  sent again. A key with `idempotency:` prevents the second.
- **A retry gives up its idempotency key**, unless it's `idempotency_until: :reserved`.
  The job being retried still holds the key, so the retry would be taken for a duplicate
  of it, and lost. Another job can take the key until the retry has run.
- **Put a group's jobs before the job that waits for them.** `perform_all_later` does that
  itself.

## Tests

They need a Tuber, on `127.0.0.1:11300` or at `TUBER_TEST_ADDRESS`, and clear nothing but
tubes of their own:

    bundle exec rake
    RAILS_VERSION=8.0 bundle update && RAILS_VERSION=8.0 bundle exec rake
