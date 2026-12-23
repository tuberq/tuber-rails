# frozen_string_literal: true

require "test_helper"

class AdapterTest < TuberRailsTest
  include ActiveSupport::Testing::ConstantStubbing

  RAN = Queue.new

  setup { RAN.clear }

  def ran = Array.new(RAN.size) { RAN.pop }

  test "Rails finds it by its name" do
    assert_instance_of ActiveJob::QueueAdapters::TuberAdapter, ActiveJob::Base.queue_adapter
    assert_equal "tuber", ActiveJob::Base.queue_adapter_name
  end

  test "a job is put in its queue's tube, and runs with its arguments" do
    klass = job_class { def perform(*args, **options) = RAN << [args, options, Tuber.current_job.id] }
    job = klass.perform_later(1, "two", three: :four)

    assert job.successfully_enqueued?
    refute job.tuber_deduplicated?
    assert_equal [1, 0, 0], counts
    work_off
    assert_equal [[[1, "two"], {three: :four}, job.provider_job_id]], ran
    assert_equal [0, 0, 0], counts
  end

  test "priority and wait are Tuber's pri and delay" do
    klass = job_class { def perform = nil }
    job = klass.set(priority: 7, wait: 1.hour).perform_later
    stats = client.jobs.find(job.provider_job_id).stats

    assert_equal ["delayed", 7], [stats.state, stats.pri]
    assert_in_delta 3600, stats.delay, 2
    assert_equal 0, client.jobs.find(klass.set(wait_until: 1.hour.ago).perform_later.provider_job_id).stats.delay
  end

  test "a job that raises is buried" do
    klass = job_class { def perform = raise(KeyError) }
    job = klass.perform_later
    work_off
    assert_equal "KeyError", client.jobs.find(job.provider_job_id).stats.bury_reason
  end

  # The three ways to lose a job.

  test "a retry isn't lost to its own idempotency key" do
    klass = job_class do
      tuber idempotency: "only-one"
      retry_on KeyError, wait: 0, attempts: 3
      def perform
        RAN << executions
        raise KeyError if executions < 3
      end
    end
    klass.perform_later
    work_off
    assert_equal [1, 2, 3], ran
    assert_equal [0, 0, 0], counts
  end

  test "a job can queue itself again under its own key" do
    klass = job_class do
      tuber idempotency: "only-one"
      def perform(left)
        RAN << left
        self.class.perform_later(left - 1) if left > 0
      end
    end
    klass.perform_later(2)
    work_off
    assert_equal [2, 1, 0], ran
  end

  test "a retry that Tuber refuses leaves the job buried, not deleted" do
    klass = job_class do
      retry_on KeyError, wait: 0
      def perform(text)
        text << ("x" * 2_000_000) # over tuber's max-job-size
        raise KeyError
      end
    end
    job = klass.perform_later(+"small")
    work_off
    assert_equal [0, 0, 1], counts
    assert_equal "Tuber::JobTooBigError", client.jobs.find(job.provider_job_id).stats.bury_reason
  end

  test "a job that Tuber refuses raises, and doesn't return false" do
    klass = job_class { def perform(text) = nil }
    assert_raises(Tuber::JobTooBigError) { klass.perform_later("x" * 2_000_000) }
  end

  test "a put whose reply is lost is sent again" do
    loser = ReplyLoser.new
    adapter = ActiveJob::QueueAdapters::TuberAdapter.new(Tuber.new(loser.address))
    klass = job_class { def perform = nil }
    klass.queue_adapter = adapter
    klass.perform_later # so that the next command is only the put
    loser.lose_next_reply
    klass.perform_later
    assert_equal [3, 0, 0], counts, "one, and the other twice"

    klass.tuber idempotency: "keyed"
    loser.lose_next_reply
    assert_predicate klass.perform_later, :tuber_deduplicated?
    assert_equal [4, 0, 0], counts, "one with a key goes in once"

    loser.lose_next_reply
    ActiveJob.perform_all_later(jobs = [klass.new, klass.new])
    assert jobs.all?(&:successfully_enqueued?)
    assert_equal [4, 0, 0], counts
  ensure
    loser.close
  end

  test "a put waits for a tuber that's restarting" do
    server = ReplyLoser.new
    klass = job_class { def perform(*) = nil }
    klass.queue_adapter = ActiveJob::QueueAdapters::TuberAdapter.new(Tuber.new(server.address))
    klass.perform_later # so that it's connected
    # Longer than the tuber gem tries for.
    server.go_away(4)
    threads = [Thread.new { klass.perform_later }, Thread.new { ActiveJob.perform_all_later(klass.new, klass.new) }]
    threads.each(&:join)
    assert_equal [4, 0, 0], counts
  ensure
    server.close
  end

  test "once tuber has been away for a while, a put raises at once" do
    server = ReplyLoser.new
    klass = job_class { def perform = nil }
    klass.queue_adapter = ActiveJob::QueueAdapters::TuberAdapter.new(Tuber.new(server.address))
    klass.perform_later
    server.close
    stub_const(ActiveJob::QueueAdapters::TuberAdapter, :PATIENCE, 3) do
      # The tuber gem tries for 2 seconds before it says so.
      assert_includes 3..6, seconds_to_fail(klass)
      assert_operator seconds_to_fail(klass), :<, 0.5
      sleep 3.1 # and another outage gets a wait of its own
      assert_includes 2.5..4, seconds_to_fail(klass)
    end
  end

  def seconds_to_fail(klass)
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    assert_raises(Tuber::NotConnected) { klass.perform_later }
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
  end

  # perform_all_later

  test "many jobs go in one put-batch for each queue" do
    klass = job_class { def perform(number) = RAN << number }
    other = job_class { def perform(number) = RAN << number }
    other.queue_as "#{queue}-other"
    jobs = [klass.new(1), other.new(2), klass.new(3).set(wait: 1.hour), klass.new(4)]
    before = client.stats.cmd_put_batch
    ActiveJob.perform_all_later(jobs)

    assert jobs.all?(&:successfully_enqueued?)
    assert_equal 4, jobs.map(&:provider_job_id).uniq.size
    assert_equal [2, 1, 0], counts
    assert_equal 1, tube("#{queue}-other").stats.current_jobs_ready
    assert_equal 2, client.stats.cmd_put_batch - before if before
  end

  test "jobs with after: are put after the group they wait for, whatever their order" do
    klass = job_class { def perform(name) = RAN << name }
    last = klass.new("last").set(after: "#{queue}-group")
    first = klass.new("first").set(group: "#{queue}-group")
    ActiveJob.perform_all_later([last, first])

    assert_equal 1, client.tubes.stats_group("#{queue}-group").waiting_jobs
    work_off
    assert_equal %w[first last], ran
  end

  test "many jobs with one refused raise, and say which got in" do
    klass = job_class { def perform(text) = nil }
    jobs = [klass.new("small"), klass.new("x" * 2_000_000)]
    assert_raises(Tuber::JobTooBigError) { ActiveJob.perform_all_later(jobs) }
    assert_equal counts.first, jobs.count(&:successfully_enqueued?)
  end
end
