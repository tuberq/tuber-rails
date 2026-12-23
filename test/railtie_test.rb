# frozen_string_literal: true

require "test_helper"

class RailtieTest < TuberRailsTest
  test "Tuber is on this machine, unless the app or TUBER_URL says where" do
    assert_equal "localhost:11300", Tuber.configuration.tuber_url
  end

  test "a job queued in a transaction is put when it commits" do
    klass = job_class { def perform = nil }
    during = nil
    ActiveRecord::Base.transaction do
      klass.perform_later
      during = counts
    end
    assert_equal [[0, 0, 0], [1, 0, 0]], [during, counts]
  end

  test "a job queued in a transaction that's rolled back isn't put" do
    klass = job_class { def perform = nil }
    ActiveRecord::Base.transaction do
      klass.perform_later
      raise ActiveRecord::Rollback
    end
    assert_equal [0, 0, 0], counts
  end

  test "a job class can have its jobs put at once" do
    klass = job_class do
      self.enqueue_after_transaction_commit = false
      def perform = nil
    end
    ActiveRecord::Base.transaction do
      klass.perform_later
      assert_equal [1, 0, 0], counts
    end
  end
end
