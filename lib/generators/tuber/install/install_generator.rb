# frozen_string_literal: true

require "rails/generators/base"

module TuberRails
  module Generators
    # bin/rails generate tuber:install
    class InstallGenerator < Rails::Generators::Base
      namespace "tuber:install"
      source_root File.expand_path("templates", __dir__)
      desc "Adds bin/jobs, which works the app's jobs, and config/tuber.rb, which says how. " \
        "Production's jobs go to Tuber."

      SETTING = "config.active_job.queue_adapter = :tuber"

      def copy_files
        copy_file "config/tuber.rb"
        copy_file "bin/jobs"
        chmod "bin/jobs", 0o755 & ~File.umask, verbose: false
      end

      def set_queue_adapter
        path = "config/environments/production.rb"
        set = /(# *)?config\.active_job\.queue_adapter\s*=.*/
        if File.read(File.join(destination_root, path)).match?(set)
          gsub_file path, set, SETTING
        else
          environment SETTING, env: "production"
        end
      end
    end
  end
end
