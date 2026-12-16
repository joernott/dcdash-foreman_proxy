# frozen_string_literal: true

require 'rake'
require 'rake/testtask'

desc 'Default: run the tests.'
task :default => :test

desc 'Test smart_proxy_dcdash.'
Rake::TestTask.new(:test) do |t|
  t.libs << 'lib'
  t.libs << 'test'
  t.test_files = FileList['test/**/*_test.rb']
  t.verbose = false
  t.warning = false
end

begin
  require 'rubocop/rake_task'
  RuboCop::RakeTask.new
rescue LoadError
  desc 'RuboCop is not available'
  task :rubocop do
    abort 'RuboCop is not available: bundle install --with rubocop'
  end
end
