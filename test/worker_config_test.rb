# frozen_string_literal: true

require "test_helper"

# Has the name of one of TuberRails's own.
class JobOptions; end

class WorkerConfigTest < TuberRailsTest
  SEEN = Queue.new

  setup { SEEN.clear }

  def config(text)
    file = Tempfile.new(["tuber", ".rb"])
    file.write(text)
    file.close
    TuberRails::WorkerConfig.load(file.path)
  ensure
    file.unlink
  end

  # Runs the config's worker while the block does.
  def working(text)
    worker = config(text).worker
    thread = Thread.new { worker.run }
    thread.report_on_exception = false
    yield worker, thread
  ensure
    worker&.stop!
    thread&.join(10)
  end

  def seen = Timeout.timeout(10) { SEEN.pop }

  # What Rails.error is told of meanwhile.
  def reported
    errors = []
    subscriber = Object.new
    subscriber.define_singleton_method(:report) { |error, **| errors << error }
    Rails.error.subscribe(subscriber)
    yield
    errors
  ensure
    Rails.error.unsubscribe(subscriber)
  end

  test "queues are those that active_job works" do
    config = config(<<~RUBY)
      active_job queues: { default: 10, "slow" => 1 }
      active_job queues: :default
      active_job queues: %w[mailers]
      lane(tubes: "search-updates") { |job| }
    RUBY
    assert_equal %w[default slow mailers], config.queues
  end

  test "active_job runs jobs, and lane whatever's in its tubes" do
    klass = job_class { def perform(number) = SEEN << [number, Rails.application.executor.active?] }
    batch = tube("#{queue}-batch")
    2.times { |i| batch.put("body #{i}") }
    working(<<~RUBY) do
      active_job queues: { "#{queue}": 2, other: 1 }, threads: 2
      lane(tubes: "#{queue}-batch", batch: 10) do |jobs|
        WorkerConfigTest::SEEN << [jobs.map(&:body), Rails.application.executor.active?]
      end
    RUBY
      assert_equal [["body 0", "body 1"], true], seen
      klass.perform_later(7)
      assert_equal [7, true], seen
    end
  end

  test "the app's other blocks can use what a job can" do
    tube.put("x")
    working(<<~RUBY) do
      on_connect { |client| WorkerConfigTest::SEEN << [client.class, Rails.application.executor.active?] }
      on_error { |error, job| WorkerConfigTest::SEEN << [error.class, job.body, Rails.application.executor.active?] }
      lane(tubes: "#{queue}") { raise KeyError }
    RUBY
      assert_equal [Tuber, true], seen
      assert_equal [KeyError, "x", true], seen
    end
  end

  test "an error is reported once, whichever it was" do
    klass = job_class { def perform = raise(KeyError) }
    errors = reported do
      working(<<~RUBY) do
        on_error { |error, _| WorkerConfigTest::SEEN << error }
        active_job queues: "#{queue}"
        lane(tubes: "#{queue}-lane") { raise IndexError }
      RUBY
        klass.perform_later
        tube("#{queue}-lane").put("x")
        2.times { seen }
      end
    end
    assert_equal [IndexError, KeyError], errors.map(&:class).sort_by(&:name)
  end

  test "an outage isn't an error for every try at the server" do
    port = TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] } # with nothing on it now
    calls = 0
    errors = reported do
      working(<<~RUBY) do |_, thread|
        on_connect do |_|
          WorkerConfigTest::SEEN << 1
          Tuber.new("127.0.0.1:#{port}")
        end
        active_job queues: "#{queue}"
      RUBY
        2.times { calls += seen }
        assert_predicate thread, :alive?
      end
    end
    assert_equal 2, calls
    assert_empty errors
  end

  test "a constant in the file is the app's, and not TuberRails's" do
    config("WorkerConfigTest::SEEN << JobOptions")
    assert_same ::JobOptions, seen
  end

  test "options go to the worker" do
    worker = config(<<~RUBY).worker
      shutdown_timeout 25
      session "worker-1"
      active_job queues: [:default, "low"], threads: 2, keep_alive: 60
    RUBY
    assert_equal [25, "worker-1"], %i[@shutdown_timeout @session].map { |name| worker.instance_variable_get(name) }
    assert_equal [[2, 60]], worker.instance_variable_get(:@lanes).map { |lane| [lane.threads, lane.keep_alive] }
  end

  test "what can't be right is refused, and says where" do
    assert_match(/tuber:install/, assert_raises(ArgumentError) { TuberRails::WorkerConfig.load("no/such.rb") }.message)
    assert_raises(ArgumentError) { config("active_job queues: :default, batch: 10") }
    assert_raises(ArgumentError) { config("active_job queues: :default, threads: 0").worker }
    assert_raises(Tuber::InvalidTubeName) { config('active_job queues: "*"').worker }
    error = assert_raises(NameError) { config("\nactive_jobs queues: :default") }
    assert_match(/tuber.*\.rb:2/, error.backtrace.first)
  end

  test "with no worker, or one that hasn't been stopped, no job is told to stop" do
    refute_predicate ActiveJob::Base.queue_adapter, :stopping?
  end
end
