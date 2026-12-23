# frozen_string_literal: true

# The tests need a Tuber, 0.33.0 or later: TUBER_TEST_ADDRESS, or else
# 127.0.0.1:11300. Each uses tubes of its own, and clears no other.
ENV["TUBER_URL"] = ENV.fetch("TUBER_TEST_ADDRESS", "127.0.0.1:11300")
ENV["RAILS_ENV"] = "test"

require "bundler/setup"
require "logger"
require "rails"
require "active_record/railtie"
require "active_job/railtie"
require "tuber-rails"
require "minitest/autorun"
require "socket"
require "tempfile"
require "timeout"
require "tmpdir"

class TestApp < Rails::Application
  config.load_defaults Rails::VERSION::STRING.to_f
  config.eager_load = false
  config.logger = Logger.new(IO::NULL)
  config.active_job.queue_adapter = :tuber
end

ENV["DATABASE_URL"] = "sqlite3::memory:"
TestApp.initialize!
Tuber.configuration.logger = Rails.logger

class TuberRailsTest < ActiveSupport::TestCase
  # A queue no other test, or run of them, has.
  def queue
    @queue ||= "tuber-rails-test-#{Process.pid}-#{SecureRandom.hex(4)}"
  end

  # A job class in the test's queue, with a name that ActiveJob can find it by.
  def job_class(&body)
    klass = Class.new(ActiveJob::Base)
    name = "Job#{SecureRandom.hex(6)}"
    TuberRailsTest.const_set(name, klass)
    klass.queue_as queue
    klass.class_eval(&body) if body
    klass
  end

  def client = @client ||= Tuber.new

  def tube(name = queue) = client.tubes[name]

  # The ready, delayed and buried jobs in the test's queue.
  def counts
    stats = tube.stats
    [stats.current_jobs_ready, stats.current_jobs_delayed, stats.current_jobs_buried]
  rescue Tuber::NotFoundError
    [0, 0, 0] # an empty tube that no one uses is gone
  end

  # Runs the queue's jobs, as Tuber::Worker does, until there are none ready.
  def work_off
    worker = Tuber.new
    worker.tubes.watch!(queue)
    loop do
      job = worker.tubes.reserve(0)
      begin
        TuberRails.perform(job)
        job.delete
      rescue => error
        job.bury(reason: error)
      end
    rescue Tuber::TimedOutError
      return
    end
  ensure
    worker.close
  end

  teardown do
    @client&.close
  end
end

# Stands between a client and tuber, and can lose the reply to a command.
class ReplyLoser
  def initialize
    @host, @port = ENV["TUBER_URL"].split(":")
    @server = TCPServer.new("127.0.0.1", 0)
    @lose = false
    @threads = [Thread.new { serve }]
  end

  def address = "127.0.0.1:#{@server.addr[1]}"

  # Cuts the connection in place of the next reply. Tuber has done the command.
  def lose_next_reply = @lose = true

  # Tuber goes away, as far as a client can tell, for so many seconds.
  def go_away(seconds)
    port = @server.addr[1]
    close
    @threads = [Thread.new do
      sleep seconds
      @server = TCPServer.new("127.0.0.1", port)
      serve
    end]
  end

  def close
    @server.close
    @threads.each(&:kill).each(&:join)
  end

  private

  def serve
    loop do
      client = @server.accept
      tuber = TCPSocket.new(@host, @port)
      @threads << Thread.new { copy(client, tuber) } << Thread.new { copy(tuber, client, replies: true) }
    end
  rescue IOError
    nil
  end

  def copy(from, to, replies: false)
    loop do
      data = from.readpartial(65_536)
      if replies && @lose
        @lose = false
        break
      end
      to.write(data)
    end
  rescue IOError, SystemCallError
    nil
  ensure
    [from, to].each do |socket|
      socket.shutdown
    rescue IOError, SystemCallError
      nil # it's closed already
    end
  end
end
