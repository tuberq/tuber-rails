# frozen_string_literal: true

# config.active_job is its, and an app can be without it: rails new --minimal
# makes one that is.
require "active_job/railtie"

module TuberRails
  class Railtie < Rails::Railtie
    # Before config/initializers, where an app can set others. The logger is where
    # the tuber gem says that a job failed, or the server is away. TUBER_URL wins
    # over tuber_url.
    initializer "tuber_rails.configuration", after: :initialize_logger, before: :load_config_initializers do
      Tuber.configuration.logger ||= Rails.logger
      Tuber.configuration.tuber_url ||= "localhost:11300"
    end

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
