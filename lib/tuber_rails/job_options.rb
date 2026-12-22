# frozen_string_literal: true

module TuberRails
  # Tuber's own options, on every ActiveJob class:
  #
  #   idempotency:       a key only one job at a time can have, in its queue
  #   idempotency_ttl:   seconds the key is kept after the job is deleted
  #   idempotency_until: :reserved, to keep the key only until the job starts
  #   concurrency:       a key whose jobs don't run at once
  #   concurrency_limit: how many of them can, if more than one
  #   rate:              a key whose jobs are spaced out, as Tuber::Rates sets
  #   group:             a group the job is in
  #   after:             a group whose jobs have to be done before it starts
  #   ttr:               seconds a worker may be silent before the job is given
  #                      to another
  #
  # @example For every job of a class. A lambda is given the job's arguments
  #   class ImportRowJob < ApplicationJob
  #     tuber idempotency: ->(row) { "row-#{row.id}" }, rate: "supplier"
  #   end
  #
  # @example For one, which wins over the class's
  #   ImportRowJob.set(group: "import-7").perform_later(row)
  #   SummaryJob.set(after: "import-7").perform_later
  module JobOptions
    extend ActiveSupport::Concern

    NAMES = %i[
      idempotency idempotency_ttl idempotency_until concurrency concurrency_limit rate group after ttr
    ].freeze

    # Where they are in a job's payload.
    PAYLOAD_KEY = "tuber"

    included do
      class_attribute :tuber_defaults, instance_accessor: false, default: {}.freeze
    end

    class_methods do
      # Sets options for every job of the class, on top of its superclass's.
      def tuber(**options)
        options.assert_valid_keys(*NAMES)
        self.tuber_defaults = tuber_defaults.merge(options).freeze
      end
    end

    # Whether tuber already had a job with this one's idempotency key, so this
    # one wasn't queued. Its provider_job_id is that job's.
    def tuber_deduplicated? = !!@tuber_deduplicated
    attr_writer :tuber_deduplicated # :nodoc:

    # Keeps the options it's given, and those it had. A retry sets only its wait.
    def set(options = {}) # :nodoc:
      own = options.slice(*NAMES)
      @tuber_options = (@tuber_options || {}).merge(own.transform_values { |value| plain(value) }) if own.any?
      super
    end

    # The options go with the job, the class's worked out, so that a retry has
    # the same ones.
    def serialize # :nodoc:
      options = tuber_options
      options.empty? ? super : super.merge(PAYLOAD_KEY => options.transform_keys(&:to_s))
    end

    def deserialize(job_data) # :nodoc:
      super
      @tuber_options = job_data[PAYLOAD_KEY]&.transform_keys(&:to_sym)
    end

    private

    def tuber_options
      own = @tuber_options || {}
      self.class.tuber_defaults.except(*own.keys).transform_values { |value| plain(work_out(value)) }.merge(own)
    end

    def work_out(value)
      return value unless value.is_a?(Proc)

      # A lambda with no parameters has no use for the arguments, and would
      # refuse them.
      value.arity.zero? ? instance_exec(&value) : instance_exec(*arguments, &value)
    end

    # As JSON has it, so that a job is put the same the first time and on a retry.
    def plain(value)
      case value
      when nil, Integer then value
      when ActiveSupport::Duration then value.to_i
      else value.to_s
      end
    end
  end
end
