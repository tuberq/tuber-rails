# frozen_string_literal: true

require "test_helper"

class WorkerTest < TuberRailsTest
  RAN = Queue.new

  test "Tuber::Worker runs ActiveJob's jobs, retries included" do
    klass = job_class do
      tuber idempotency: ->(number) { "job-#{number}" }
      retry_on KeyError, wait: 0
      def perform(number)
        raise KeyError if executions == 1
        RAN << number
      end
    end
    worker = Tuber::Worker.new
    worker.lane(tubes: queue, threads: 3) { |job| TuberRails.perform(job) }
    thread = Thread.new { worker.run }
    ActiveJob.perform_all_later(Array.new(20) { |i| klass.new(i) })
    ran = Timeout.timeout(20) { Array.new(20) { RAN.pop } }
    worker.stop!
    thread.join(10)

    assert_equal (0...20).to_a, ran.sort
    assert_equal [0, 0, 0], counts
  end
end
