# frozen_string_literal: true

require "test_helper"
require "rails/generators/test_case"

class InstallGeneratorTest < Rails::Generators::TestCase
  # As bin/rails finds it, by its name.
  tests Rails::Generators.find_by_namespace("tuber:install")
  destination Dir.mktmpdir("tuber-rails-generator")

  setup do
    prepare_destination
    production "  # config.active_job.queue_adapter = :resque\n"
  end

  def production(settings)
    path = File.join(destination_root, "config/environments/production.rb")
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "Rails.application.configure do\n#{settings}end\n")
  end

  test "writes a worker that runs, and a config that's right" do
    run_generator
    assert_file "bin/jobs", /TuberRails\.work/
    assert File.executable?(File.join(destination_root, "bin/jobs"))
    assert_equal "default (3 threads)", TuberRails::WorkerConfig.load(File.join(destination_root, "config/tuber.rb")).to_s
  end

  test "what the config has commented out is right too" do
    run_generator
    path = File.join(destination_root, "config/tuber.rb")
    File.write(path, File.read(path).gsub(/^#   ?/, "").gsub(/^(?!active_job|lane|end|on_connect|shutdown_timeout|  ).*/, ""))
    config = TuberRails::WorkerConfig.load(path)

    assert_equal "default (3 threads); default, mailers, slow (3 threads); search-updates (1 thread)", config.to_s
    assert_instance_of Tuber::Worker, config.worker
  end

  test "production's jobs go to Tuber, in place of what was set" do
    ["  # config.active_job.queue_adapter = :resque\n", "  config.active_job.queue_adapter = :solid_queue\n", ""].each do |was|
      production(was)
      run_generator
      assert_file("config/environments/production.rb") do |file|
        assert_equal ["config.active_job.queue_adapter = :tuber"], file.lines.grep(/queue_adapter/).map(&:strip), was
      end
    end
  end
end
