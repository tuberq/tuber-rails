# frozen_string_literal: true

module TuberRails
  class Railtie < Rails::Railtie
    # Puts a job once the transaction it was queued in commits. Tuber isn't part
    # of the transaction, so a worker could otherwise start the job before the
    # rows it needs are there, or run one whose rows were rolled back.
    #
    # Before Rails' own, so that an app's config.active_job setting wins. A job
    # class can turn it off with self.enqueue_after_transaction_commit = false.
    initializer "tuber_rails.enqueue_after_transaction_commit",
      before: "active_job.enqueue_after_transaction_commit" do |app|
      if app.config.active_job.queue_adapter.to_s == "tuber"
        ActiveSupport.on_load(:active_job) { self.enqueue_after_transaction_commit = true }
      end
    end
  end
end
