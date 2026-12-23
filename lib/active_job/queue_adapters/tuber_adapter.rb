# frozen_string_literal: true

require "active_job/queue_adapters/abstract_adapter"

module ActiveJob
  module QueueAdapters
    # Puts jobs into Tuber, each in the tube its queue names. Set it with
    #
    #   config.active_job.queue_adapter = :tuber
    #
    # A job that Tuber refuses, or can't be asked to take, raises the tuber gem's
    # own error. It isn't an ActiveJob::EnqueueError, which ActiveJob rescues:
    # perform_later would return false, which few callers check. And a retry's
    # would be lost, as its worker, seeing no error, deletes the original.
    class TuberAdapter < AbstractAdapter
      # Seconds that puts wait for a Tuber that's away, from when the first finds it
      # so: enough for a restart. After that each raises at once, so that a longer
      # outage doesn't hold up every web request.
      PATIENCE = 10

      # How often a put is sent if its reply doesn't come.
      TRIES = 3

      # The connection dropped, so tuber may have the job or not. The client has
      # reconnected, or it would have raised Tuber::NotConnected.
      REPLY_LOST = [IOError, SystemCallError].freeze

      # @param [Tuber, nil] client nil for TuberRails.client
      def initialize(client = nil)
        super()
        @client = client
      end

      def enqueue(job)
        put(job)
      end

      def enqueue_at(job, timestamp)
        put(job, at: timestamp)
      end

      # ActiveJob.perform_all_later's way in: a round trip for each queue's
      # thousand jobs, not each job.
      #
      # Jobs with after: go last, in the order given. Put before the jobs of its
      # group, one would find the group empty, and start.
      #
      # When one is refused, the jobs before it are in, and marked so with
      # successfully_enqueued?. The rest aren't sent, and the error is raised.
      #
      # @return [Integer] How many were put
      def enqueue_all(jobs)
        jobs.each { |job| job.successfully_enqueued = false }
        entries = jobs.map { |job| Entry.new(job, job.scheduled_at&.to_f) }
        waiting, others = entries.partition(&:after?)
        batches = others.group_by(&:tube).values + waiting.chunk_while { |a, b| a.tube == b.tube }.to_a
        batches.each { |batch| put_all(batch) }
        jobs.count(&:successfully_enqueued?)
      end

      # Whether a job with steps should stop at its next checkpoint, to go on from
      # there in another worker (ActiveJob::Continuable, in Rails 8.1).
      def stopping?(_job = nil) = TuberRails.stopping?

      private

      def client = @client || TuberRails.client

      def put(job, at: nil)
        entry = Entry.new(job, at)
        until_answered { put_once(entry) }
      end

      def put_once(entry, keyed: true)
        accept(entry, client.tubes[entry.tube].put(entry.body, **entry.options(keyed: keyed)))
      end

      # One tube's jobs.
      def put_all(entries)
        until_answered do
          results = client.tubes[entries.first.tube].put_batch(entries.map { |entry| [entry.body, entry.options] })
          entries.zip(results) { |entry, result| accepted(entry, result) }
        rescue Tuber::PutBatchFailure => e
          done = entries.shift(e.inserted.size)
          done.zip(e.inserted) { |entry, result| accepted(entry, result) }
          raise
        end
      end

      # Runs the block again while Tuber doesn't answer its put, within limits.
      def until_answered
        tries = 0
        begin
          yield
        rescue Tuber::NotConnected
          raise if out_of_patience?
          sleep 0.25
          retry
        rescue *REPLY_LOST
          # Sent again, a job without a key can run twice. Not sent, it can be
          # lost, and jobs have to stand running twice in any case.
          raise if (tries += 1) >= TRIES
          retry
        end
      end

      def out_of_patience?
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        # If no put has found it away for that long, this is another outage.
        @away_since = now if @last_away.nil? || now - @last_away > PATIENCE
        @last_away = now
        now - @away_since >= PATIENCE
      end

      def accepted(entry, result)
        accept(entry, result)
        entry.job.successfully_enqueued = true
      end

      # A put with an idempotency key can be answered with a job that has it.
      #
      # If that's the job this thread is running, the put is a retry of it, or
      # the job queueing itself again, and only looks like a duplicate: the
      # worker will delete that job when it's done, and nothing would be left. So
      # it's put again without the key. Until it has run, another job can take
      # the key. One put with idempotency_until: :reserved has no key by now, so
      # this doesn't come up.
      def accept(entry, result)
        return put_once(entry, keyed: false) if result[:state] && own_job?(result[:id])

        entry.job.provider_job_id = result[:id]
        entry.job.tuber_deduplicated = !result[:state].nil?
      end

      def own_job?(id)
        Tuber.current_job&.id.to_s == id.to_s
      end

      # A job as a put has it.
      class Entry # :nodoc:
        attr_reader :job, :body

        def initialize(job, at)
          @job = job
          @at = at
          payload = job.serialize
          @tuber = payload.fetch(TuberRails::JobOptions::PAYLOAD_KEY, {})
          @body = JSON.generate(payload)
        end

        def tube = @job.queue_name

        def after? = !@tuber["after"].nil?

        # Tuber's names for the options, without those that aren't set. The delay
        # is worked out each time, as a put can be sent again some time later.
        def options(keyed: true)
          {
            pri: @job.priority,
            delay: @at && [(@at - Time.now.to_f).ceil, 0].max,
            ttr: @tuber["ttr"],
            idp: (idempotency if keyed),
            con: with(@tuber["concurrency"], @tuber["concurrency_limit"]),
            rate: @tuber["rate"],
            grp: @tuber["group"],
            aft: @tuber["after"]
          }.compact
        end

        private

        def idempotency
          ttl, till = @tuber.values_at("idempotency_ttl", "idempotency_until")
          return with(@tuber["idempotency"], ttl) if till.nil?
          raise ArgumentError, "idempotency_until: can only be :reserved, not #{till.inspect}" unless till == "reserved"
          raise ArgumentError, "a job can't have both idempotency_ttl: and idempotency_until:" if ttl

          with(@tuber["idempotency"], :until_reserved)
        end

        def with(key, extra) = (key && extra) ? [key, extra] : key
      end
      private_constant :Entry
    end
  end
end
