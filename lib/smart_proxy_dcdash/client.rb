# frozen_string_literal: true

# SPDX-License-Identifier: GPL-3.0-or-later

require 'json'
require 'net/http'
require 'openssl'
require 'uri'

module Proxy
  module Dcdash
    # Error is a failed request to dcdash. status is the HTTP status (nil if dcdash could not
    # be reached), code the stable error code of dcdash's ErrorBody (e.g. "conflict").
    class Error < StandardError
      attr_reader :status, :code

      def initialize(message, status = nil, code = nil)
        super(message)
        @status = status
        @code = code
      end

      def not_found?
        status == 404
      end
    end

    # Client calls dcdash's REST API with an API token for the REST API
    # (Authorization: Bearer dcd_...). It needs only the Ruby standard library.
    class Client
      include ::Proxy::Log

      DEFAULT_TIMEOUT = 30

      attr_reader :url, :timeout

      # settings: :url (https://dcdash.example.com), :token or :token_file, :ca_file (PEM file to
      # verify dcdash's certificate; default: the system's CAs), :timeout (seconds).
      def initialize(settings)
        @url = URI.parse(settings[:url].to_s.chomp('/'))
        raise ArgumentError, "dcdash: url must be an http(s) URL, not #{settings[:url].inspect}" unless @url.is_a?(URI::HTTP) && @url.host

        @token = self.class.token(settings)
        @ca_file = settings[:ca_file]
        @timeout = (settings[:timeout] || DEFAULT_TIMEOUT).to_i
      end

      # token returns the API token from :token or the first line of :token_file.
      def self.token(settings)
        token = settings[:token].to_s.strip
        token = File.read(settings[:token_file]).lines.first.to_s.strip if token.empty? && settings[:token_file]
        raise ArgumentError, 'dcdash: set token or token_file (an API token created with dcdash token create --api)' if token.empty?

        token
      end

      def get(path, query = {})
        request(Net::HTTP::Get, path, query)
      end

      def post(path, body)
        request(Net::HTTP::Post, path, {}, body)
      end

      def put(path, body)
        request(Net::HTTP::Put, path, {}, body)
      end

      def delete(path, query = {})
        request(Net::HTTP::Delete, path, query)
      end

      # escape encodes one segment of a path, e.g. a zone name or a reservation ID.
      def self.escape(segment)
        URI.encode_www_form_component(segment.to_s).gsub('+', '%20')
      end

      private

      def request(klass, path, query = {}, body = nil)
        uri = @url.dup
        uri.path = @url.path + path
        query = query.compact
        uri.query = URI.encode_www_form(query) unless query.empty?
        req = klass.new(uri)
        req['Authorization'] = "Bearer #{@token}"
        req['Accept'] = 'application/json'
        req['User-Agent'] = "smart_proxy_dcdash/#{VERSION}"
        unless body.nil?
          req['Content-Type'] = 'application/json'
          req.body = JSON.generate(body)
        end
        logger.debug("dcdash: #{req.method} #{uri.request_uri}")
        response = http(uri).request(req)
        parse(req, uri, response)
      rescue Error
        raise
      rescue StandardError => e
        raise Error, "dcdash: #{req&.method} #{uri&.request_uri}: #{e.message}"
      end

      def http(uri)
        h = Net::HTTP.new(uri.host, uri.port)
        h.open_timeout = @timeout
        h.read_timeout = @timeout
        if uri.scheme == 'https'
          h.use_ssl = true
          h.verify_mode = OpenSSL::SSL::VERIFY_PEER
          h.ca_file = @ca_file if @ca_file
        end
        h
      end

      def parse(req, uri, response)
        data = response.body.to_s.empty? ? nil : JSON.parse(response.body)
        return data if response.is_a?(Net::HTTPSuccess)

        err = data.is_a?(Hash) && data['error'].is_a?(Hash) ? data['error'] : {}
        message = err['message'] || response.message
        raise Error.new("dcdash: #{req.method} #{uri.request_uri}: #{response.code} #{err['code']}: #{message}",
                        response.code.to_i, err['code'])
      rescue JSON::ParserError
        raise Error.new("dcdash: #{req.method} #{uri.request_uri}: #{response.code}: not JSON", response.code.to_i)
      end
    end
  end
end
