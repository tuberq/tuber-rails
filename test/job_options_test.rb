# frozen_string_literal: true

require "test_helper"

class JobOptionsTest < TuberRailsTest
  def stats(job) = client.jobs.find(job.provider_job_id).stats

  test "a class's options are worked out from the job's arguments" do
    key = queue
    klass = job_class do
      tuber idempotency: ->(row, **) { "#{key}-row-#{row}" }, idempotency_ttl: 5.minutes,
        concurrency: -> { "#{key}-#{queue_name.size}" }, concurrency_limit: 3, rate: "#{key}-supplier", ttr: 45
      def perform(row, force: false) = nil
    end
    job = stats(klass.perform_later(9, force: true))

    assert_equal ["#{key}-row-9", 300], [job.idempotency_key, job.idempotency_ttl]
    assert_equal ["#{key}-#{key.size}", 3], [job.concurrency_key, job.concurrency_limit]
    assert_equal ["#{key}-supplier", 45], [job.rate_key, job.ttr]
  end

  test "set wins over the class, for that job only" do
    klass = job_class do
      tuber ttr: 45, group: "class-group"
      def perform = nil
    end
    assert_equal [50, "class-group"], stats(klass.set(ttr: 50).perform_later).then { |s| [s.ttr, s.group] }
    assert_equal 45, stats(klass.perform_later).ttr
    assert_nil stats(klass.set(group: nil).perform_later).group
  end

  test "set adds to what was set before" do
    klass = job_class { def perform = nil }
    job = klass.new.set(ttr: 50, group: "#{queue}-a").set(group: "#{queue}-b")
    job.enqueue(priority: 3)
    assert_equal [50, "#{queue}-b", 3], stats(job).then { |s| [s.ttr, s.group, s.pri] }
  end

  test "a class has its superclass's options, and can change them" do
    parent = job_class { tuber ttr: 45, rate: "parent" }
    child = Class.new(parent) { tuber ttr: 50 }
    assert_equal({ttr: 50, rate: "parent"}, child.tuber_defaults)
    assert_equal({ttr: 45, rate: "parent"}, parent.tuber_defaults)
    assert_empty ActiveJob::Base.tuber_defaults
  end

  test "a duplicate has the first job's id, and says that it's one" do
    klass = job_class do
      tuber idempotency: ->(row) { "row-#{row}" }
      def perform(row) = nil
    end
    first, again, other = [1, 1, 2].map { |row| klass.perform_later(row) }

    assert_equal [false, true, false], [first, again, other].map(&:tuber_deduplicated?)
    assert_equal first.provider_job_id, again.provider_job_id
    assert_equal [2, 0, 0], counts
  end

  test "a key held until the job starts is still the retry's" do
    klass = job_class do
      tuber idempotency: "one", idempotency_until: :reserved
      retry_on KeyError, wait: 1.hour
      def perform = raise(KeyError)
    end
    klass.perform_later
    work_off
    assert_equal [0, 1, 0], counts
    assert_predicate klass.perform_later, :tuber_deduplicated?
  end

  test "a retry has the options the job was put with" do
    klass = job_class do
      retry_on KeyError, wait: 1.hour
      def perform = raise(KeyError)
    end
    klass.set(ttr: 50, group: "#{queue}-group", concurrency: "#{queue}-key", concurrency_limit: 2).perform_later
    work_off
    retried = tube.peek(:delayed).stats

    assert_equal [50, "#{queue}-group", "#{queue}-key", 2],
      [retried.ttr, retried.group, retried.concurrency_key, retried.concurrency_limit]
  end

  test "jobs without options have nothing added to them" do
    refute_includes job_class.new.serialize, "tuber"
  end

  test "what can't be right is refused, and nothing is put" do
    klass = job_class { def perform = nil }
    assert_raises(ArgumentError) { klass.tuber(idempotent: "a") }
    assert_raises(ArgumentError) { klass.set(idempotency: "a", idempotency_until: :deleted).perform_later }
    assert_raises(ArgumentError) { klass.set(idempotency: "a", idempotency_until: :reserved, idempotency_ttl: 5).perform_later }
    assert_raises(ArgumentError) { klass.set(group: "not a key").perform_later }
    assert_equal [0, 0, 0], counts
  end
end
