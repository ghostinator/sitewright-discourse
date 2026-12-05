# frozen_string_literal: true

module ::Sitewright
  # Do-not-index rules from Sitewright: paths where * matches anything, matched against the path with its query, or the path alone when the rule has no "?".
  # Only these globs are accepted (never a raw regular expression), at most MAX_RULES of at most MAX_LEN characters with at most MAX_STARS stars.
  module Noindex
    MAX_RULES = 200
    MAX_LEN = 300
    MAX_STARS = 5
    MAX_PATH = 2000
    TIMEOUT = 0.05

    class << self
      attr_accessor :loader # -> list of rule strings; set by plugin.rb

      def clean(rules)
        list = rules.is_a?(Array) ? rules : []
        list.select { |r| r.is_a?(String) && r.match?(%r{\A[/*]}) && r.length <= MAX_LEN && r.count("*") <= MAX_STARS && r !~ /[[:cntrl:][:space:]]/ }.uniq.first(MAX_RULES)
      end

      def regexp(rule)
        Regexp.new("\\A#{Regexp.escape(rule).gsub("\\*", ".*")}\\z", timeout: TIMEOUT)
      end

      def matches?(rules, path_and_query)
        s = path_and_query.to_s[0, MAX_PATH]
        path = s.split("?", 2).first
        rules.any? do |rule|
          re = (@compiled ||= {})[rule] ||= regexp(rule)
          re.match?(s) || (!rule.include?("?") && re.match?(path))
        end
      rescue Regexp::TimeoutError
        false
      end

      # The rules come from the plugin store through a one-minute cache (a stale answer only delays a change by a minute).
      def match?(path_and_query)
        rules = Discourse.cache.fetch("sitewright:noindex:rules", expires_in: 1.minute) { clean(loader&.call) }
        rules.any? && matches?(rules, path_and_query)
      end
    end
  end
end
