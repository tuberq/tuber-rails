# tuber-rails

Runs a Rails app's jobs on [Tuber](https://github.com/tuberq/tuber): an ActiveJob
adapter, with Tuber's unique jobs, concurrency and rate limits, and job groups as options
on a job.

**Not released yet**, but for a prerelease that holds the name. Recurring jobs are still
to come.

It needs Rails 8.0, Ruby 3.2 and Tuber 0.33.0, or later.

## Setup

```ruby
# Gemfile
gem "tuber-rails", github: "tuberq/tuber-rails"
```

```sh
bundle install
bin/rails generate tuber:install
```

That sets production's `config.active_job.queue_adapter` to `:tuber`, and writes
`bin/jobs`, which works the jobs, and `config/tuber.rb`, which says how. The server's
address is in `TUBER_URL`, or `Tuber.configuration.tuber_url`, and is `localhost:11300`
unless set. Each queue is a tube of the same name.

## Working jobs

`bin/jobs` runs until it's sent `TERM` or `INT`:

```ruby
# config/tuber.rb
active_job queues: { default: 10, mailers: 5, slow: 2 }, threads: 3
active_job queues: :default, threads: 1 # so that slow jobs can't take every thread

lane tubes: "search-updates", batch: 1000, retries: 5 do |jobs|
  SearchIndex.push(jobs.map(&:body))
end
```

| | |
|---|---|
| `active_job` | Threads that run ActiveJob's jobs. A Hash gives each queue a weight, its share of the threads' time |
| `lane` | Threads that give jobs to a block, for what ActiveJob can't do: jobs in batches, retried without a new put, or with bodies of their own. Its options are [`Tuber::Worker#lane`](https://github.com/tuberq/tuber-ruby#running-a-worker)'s |
| `on_connect` | A block that's given each thread's `Tuber` before it takes a job, to set the limits of `concurrency:` and `rate:` keys, say |
| `on_error` | A block that's told of each error. `Rails.error` is too, without it |
| `shutdown_timeout` | Seconds that running jobs have to finish once it's told to stop, 8 unless set. What's left goes to another worker at once. Docker kills a container after 10, so give it longer too |
| `session` | A name for this worker. One that's killed gives back its jobs as soon as another starts with its name |

- **Queues go by their full names**, with `config.active_job.queue_name_prefix` if it's
  set. Rails doesn't add that to the queue of a job class without a `queue_as`.
- **A job in a queue that isn't listed waits for ever.** An app can test that they all are:

  ```ruby
  test "every job's queue is worked" do
    Rails.application.eager_load!
    worked = TuberRails::WorkerConfig.load(Rails.root.join("config/tuber.rb")).queues
    assert_empty ApplicationJob.descendants.map { |job| job.new.queue_name }.uniq - worked
  end
  ```
- **Each thread needs a database connection**, if its jobs use the database.
- **A worker that can't go on ends with an error**, as when one of its threads dies, so run
  it under something that starts it again. It waits for a server that's away.
- **A job with steps** ([`ActiveJob::Continuable`](https://api.rubyonrails.org/classes/ActiveJob/Continuation.html),
  Rails 8.1) stops at its next checkpoint when the worker is told to, and goes on from
  there in the next.
- **For workers of different kinds**, copy `bin/jobs` and give each a file of its own:
  `TuberRails.work("config/tuber_slow.rb")`.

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
- **`perform_later` raises if Tuber can't take the job**, and doesn't return false. If
  Tuber is away, as while it restarts, it waits for about 10 seconds first. Once that
  has run out it raises at once, so a longer outage doesn't hold up every web request.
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
