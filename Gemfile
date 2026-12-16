# frozen_string_literal: true

source 'https://rubygems.org'

gemspec

group :rubocop do
  gem 'rubocop', '~> 1.69'
  gem 'rubocop-performance'
  gem 'rubocop-rake'
end

group :test do
  # Dependencies of the smart proxy's DHCP module (its bundler.d/dhcp.rb), not of its gemspec.
  gem 'concurrent-ruby', '~> 1.0', :require => 'concurrent'
  gem 'mocha'
  gem 'rack-test'
  gem 'rake'
  gem 'smart_proxy', :github => 'theforeman/smart-proxy', :branch => ENV.fetch('SMART_PROXY_BRANCH', 'develop')
  gem 'test-unit'
  gem 'webmock'
end
