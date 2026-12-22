# frozen_string_literal: true

require "json"
require "active_job"
require "tuber"

unless Tuber.respond_to?(:with_current_job)
  raise LoadError, "tuber-rails needs version 0.24.0 of the tuber gem, and this is #{Tuber::VERSION}. " \
    "Until it's released, use the main branch of https://github.com/tuberq/tuber-ruby"
end

require "tuber_rails/version"
require "tuber_rails/job_options"

# ActiveJob on Tuber. The module isn't Tuber::Rails, as Tuber is a class: a
# plain `Rails` in its code would then be this one.
module TuberRails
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
    # @example
    #   worker = Tuber::Worker.new
    #   worker.lane(tubes: "default", threads: 3) { |job| TuberRails.perform(job) }
    #   worker.run
    def perform(job)
      Tuber.with_current_job(job) { ActiveJob::Base.execute(JSON.parse(job.body)) }
    end
  end
end

# Rails finds an adapter by its name only if it's been declared.
ActiveJob::QueueAdapters.autoload :TuberAdapter, "active_job/queue_adapters/tuber_adapter"

ActiveSupport.on_load(:active_job) { include TuberRails::JobOptions }

require "tuber_rails/railtie" if defined?(Rails::Railtie)
