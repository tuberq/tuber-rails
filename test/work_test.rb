# frozen_string_literal: true

require "test_helper"

# bin/jobs as the generator writes it, in an app of its own and a process of its own.
class WorkTest < TuberRailsTest
  setup do
    @root = Dir.mktmpdir("tuber-rails-app")
    @log = File.join(@root, "ran.txt")
    @output = File.join(@root, "output.txt")
    FileUtils.mkdir_p([File.join(@root, "bin"), File.join(@root, "config")])
    FileUtils.cp(File.expand_path("../lib/generators/tuber/install/templates/bin/jobs", __dir__), File.join(@root, "bin"))
    File.write(File.join(@root, "config/environment.rb"), <<~RUBY)
      require "bundler/setup"
      require "logger"
      require "rails"
      require "active_job/railtie"
      require "tuber-rails"

      class WorkedApp < Rails::Application
        config.root = #{@root.inspect}
        config.load_defaults Rails::VERSION::STRING.to_f
        config.eager_load = false
        config.logger = Logger.new($stdout)
        config.active_job.queue_adapter = :tuber
      end
      WorkedApp.initialize!
      Rails.error.subscribe(Class.new { def report(error, **) = puts("reported \#{error.class}") }.new)

      # Has the name of a class here, as the job's put from here.
      class WorkTest
        class LineJob < ActiveJob::Base
          def perform(line) = File.write(#{@log.inspect}, "\#{line}\\n", mode: "a")
        end

        class StepsJob < ActiveJob::Base
          if defined?(ActiveJob::Continuable)
            include ActiveJob::Continuable
            self.resume_options = {wait: 0}
          end

          def perform(steps)
            step(:lines, start: 0) do |step|
              while step.cursor < steps
                File.write(#{@log.inspect}, "\#{step.cursor}\\n", mode: "a")
                sleep 0.05
                step.advance!
              end
            end
          end
        end
      end
    RUBY
  end

  teardown do
    if @pid
      Process.kill(:KILL, @pid)
      Process.wait(@pid)
    end
    FileUtils.rm_rf(@root)
  end

  class LineJob < ActiveJob::Base; end

  class StepsJob < ActiveJob::Base; end

  def start(config)
    File.write(File.join(@root, "config/tuber.rb"), config)
    @pid = Process.spawn({"BUNDLE_GEMFILE" => Bundler.default_gemfile.to_s}, RbConfig.ruby, "bin/jobs",
      chdir: @root, out: [@output, "a"], err: [:child, :out])
  end

  # @return [Process::Status]
  def ended
    Timeout.timeout(20) { Process.wait(@pid) }
    @pid = nil
    $?
  end

  def stop
    Process.kill(:TERM, @pid)
    ended
  end

  def lines = File.exist?(@log) ? File.readlines(@log, chomp: true) : []

  def output = File.read(@output)

  # Whether a worker has one of the queue's jobs.
  def running?
    tube.stats.current_jobs_reserved > 0
  rescue Tuber::NotFoundError
    false
  end

  def eventually
    Timeout.timeout(20) { sleep 0.02 until yield }
  rescue Timeout::Error
    flunk "it didn't happen: #{lines.inspect}\n#{output}"
  end

  test "works jobs until it's sent TERM" do
    LineJob.set(queue: queue).perform_later("one")
    start("active_job queues: #{queue.inspect}, threads: 2")
    eventually { lines == ["one"] }

    assert_predicate stop, :success?, -> { output }
    assert_match(/\[tuber\] working #{queue} \(2 threads\)/, output)
    assert_equal [0, 0, 0], counts
  end

  test "ends with an error when the worker can't go on, and reports it" do
    start("on_connect { raise KeyError, 'no such limit' }\nactive_job queues: #{queue.inspect}")

    refute_predicate ended, :success?
    assert_match(/no such limit \(KeyError\)/, output)
    assert_equal 1, output.scan("reported KeyError").size
  end

  test "a job with steps stops with the worker, and goes on from there in the next" do
    skip "Rails #{Rails.version} has no steps" unless ActiveJob.const_defined?(:Continuable)

    StepsJob.set(queue: queue, idempotency: "steps").perform_later(60)
    config = "active_job queues: #{queue.inspect}"
    start(config)
    eventually { lines.size >= 5 }
    assert_predicate stop, :success?, -> { output }
    done = lines.size
    assert_operator done, :<, 60
    assert_equal [1, 0, 0], counts

    start(config)
    eventually { lines.size >= 60 && counts == [0, 0, 0] && !running? }
    assert_predicate stop, :success?, -> { output }
    assert_equal (0...60).map(&:to_s), lines
    assert_equal [0, 0, 0], counts
  end
end
