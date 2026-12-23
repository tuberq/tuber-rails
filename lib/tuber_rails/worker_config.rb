# frozen_string_literal: true

module TuberRails
  # What config/tuber.rb is run in: it says what the app's worker works, and how.
  # Its methods are Tuber::Worker's, and #active_job.
  #
  # The app's blocks run as Rails runs a request or a job, so that what they use,
  # such as a database connection, is given back after.
  class WorkerConfig
    # @param [String, Pathname] path
    # @return [TuberRails::WorkerConfig]
    # @raise [ArgumentError] There's no such file
    def self.load(path)
      unless File.exist?(path)
        raise ArgumentError, "no #{path}, which says what to work: bin/rails generate tuber:install writes one"
      end

      config = new
      # As if at the top level. In an instance_eval here, a constant in the file
      # could be one of this module's, and not the app's.
      scope = TOPLEVEL_BINDING.eval("->(config) { config.instance_eval { binding } }").call(config)
      scope.eval(File.read(path), path.to_s)
      config
    end

    def initialize
      @options = {}
      @lanes = []
      @queues = []
    end

    # Adds threads that run ActiveJob's jobs.
    #
    # An error a job doesn't handle, with retry_on say, buries it.
    #
    # @param [String, Symbol, Array, Hash{String, Symbol => Integer}] queues The
    #   queues, by their full names: with config.active_job.queue_name_prefix,
    #   they have it. A Hash gives each a weight, its share of the threads' time.
    # @param [Integer] threads How many. Each needs a database connection of its
    #   own, if the jobs use one.
    # @param [Numeric] options keep_alive:, as for Tuber::Worker#lane
    def active_job(queues:, threads: 1, **options)
      options.assert_valid_keys(:keep_alive)
      @queues << queues
      # Not in the reloader, as ActiveJob does that itself.
      @lanes << [{tubes: queues, threads: threads, **options}, ->(job) { TuberRails.perform(job) }]
    end

    # Adds threads that give jobs to the block, for what ActiveJob can't do:
    # jobs in batches, retried without a new put, or with bodies of their own.
    #
    # An error it raises is reported to Rails.error, as a job's is.
    #
    # @param options As for Tuber::Worker#lane
    # @yield [job] A Tuber::Job, or an Array of them with batch:
    def lane(**options, &block)
      raise ArgumentError, "a lane needs a block, to give its jobs to" unless block

      @lanes << [options, ->(given) { Rails.application.reloader.wrap { block.call(given) } }]
    end

    # As Tuber::Worker#on_connect.
    #
    # @yield [client] A thread's Tuber, before it takes a job
    def on_connect(&block) = @on_connect = block

    # As Tuber::Worker#on_error. Rails.error has been told already.
    #
    # @yield [error, job] The job, or an Array of them in a lane with batch:
    def on_error(&block) = @on_error = block

    # @param [Numeric] seconds How long running jobs have to finish once the
    #   worker is told to stop, 8 unless set. Whatever runs the worker has to wait
    #   for longer than that before it kills it.
    def shutdown_timeout(seconds) = @options[:shutdown_timeout] = seconds

    # @param [String, nil] name As Tuber::Worker.new's session:. A worker that was
    #   killed gives back its jobs as soon as one with its name starts.
    def session(name) = @options[:session] = name

    # @return [Tuber::Worker]
    # @raise [ArgumentError] An option is wrong
    def worker
      worker = Tuber::Worker.new(**@options)
      @lanes.each { |options, handler| worker.lane(**options, &handler) }
      worker.on_connect { |client| in_executor { @on_connect.call(client) } } if @on_connect
      worker.on_error { |error, job| in_executor { @on_error.call(error, job) } } if @on_error
      worker
    end

    # The queues that active_job works, for an app to test that they're all of
    # those its jobs go to. A job in any other waits for ever.
    #
    # @return [Array<String>]
    def queues
      @queues.flat_map { |queues| queues.is_a?(Hash) ? queues.keys : Array(queues) }.map(&:to_s).uniq
    end

    # The lanes on one line, for a log.
    def to_s
      @lanes.map do |options, _|
        tubes = options[:tubes]
        threads = options.fetch(:threads, 1)
        "#{Array(tubes.is_a?(Hash) ? tubes.keys : tubes).join(", ")} (#{threads} #{"thread".pluralize(threads)})"
      end.join("; ")
    end

    private

    # Not executor.wrap, which reports an error. on_connect raises one for each
    # try at a server that's away, and an outage would fill an error tracker.
    def in_executor
      running = Rails.application.executor.run!
      yield
    ensure
      running&.complete!
    end
  end
end
