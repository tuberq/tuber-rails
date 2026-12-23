# frozen_string_literal: true

require "json"
require "active_job"
require "tuber"

require "tuber_rails/version"
require "tuber_rails/job_options"

# ActiveJob on Tuber. The module isn't Tuber::Rails, as Tuber is a class: a
# plain `Rails` in its code would then be this one.
module TuberRails
  autoload :WorkerConfig, "tuber_rails/worker_config"

  @lock = Mutex.new

  class << self
    # The client that jobs are put with, one for the process. Threads can share
    # it, and a forked process makes its own. Its address is
    # Tuber.configuration.tuber_url, or TUBER_URL.
    #
    # @return [Tuber]
    def client
      @lock.synchronize do
        @client = nil unless @pid == Process.pid
        @pid = Process.pid
        @client ||= Tuber.new
      end
    end

    # Runs a job that a worker has reserved, if the adapter put it. An error the
    # job doesn't handle is raised, for the worker to bury the job.
    #
    # @param [Tuber::Job] job
    def perform(job)
      Tuber.with_current_job(job) { ActiveJob::Base.execute(JSON.parse(job.body)) }
    end

    # Works jobs until the process is sent TERM or INT. bin/jobs calls it.
    #
    # @param [String, Pathname] path The file that says which, from the app's
    #   root (see TuberRails::WorkerConfig)
    # @raise [Exception] What stopped the worker, as Tuber::Worker#run raises it.
    #   Rails.error is told of it too.
    def work(path = "config/tuber.rb")
      config = WorkerConfig.load(Rails.root.join(path))
      @worker = config.worker
      Rails.logger.info("[tuber] working #{config}")
      Rails.error.record(Exception) { @worker.run }
    end

    # @return [Boolean] Whether #work has been told to stop, and jobs should
    #   finish early if they can
    def stopping? = !!@worker&.stopping?
  end
end

# Rails finds an adapter by its name only if it's been declared.
ActiveJob::QueueAdapters.autoload :TuberAdapter, "active_job/queue_adapters/tuber_adapter"

ActiveSupport.on_load(:active_job) { include TuberRails::JobOptions }

require "tuber_rails/railtie" if defined?(Rails::Railtie)
