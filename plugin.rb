# frozen_string_literal: true

# name: sitewright-discourse
# about: Lets a Sitewright installation you own ask this forum for its plugin version and the pages that were not found, and tell it which pages search engines should leave out. Sitewright always asks; this plugin never calls out.
# version: 1.0.1
# authors: Sitewright
# url: https://github.com/ghostinator/sitewright-discourse

enabled_site_setting :sitewright_enabled

module ::Sitewright
  PLUGIN_NAME = "sitewright"
  VERSION = "1.0.1"
end

require_relative "lib/sitewright/signature"
require_relative "lib/sitewright/not_found_log"
require_relative "lib/sitewright/noindex"
require_relative "lib/sitewright/app"

after_initialize do
  Sitewright::Noindex.loader =
    lambda do
      stored = PluginStore.get(Sitewright::PLUGIN_NAME, "noindex")
      stored.is_a?(Hash) ? stored["rules"] : []
    end

  module ::Sitewright::NoindexHeader
    extend ActiveSupport::Concern

    included { after_action :sitewright_noindex_header }

    private

    # A page the owner listed in Sitewright gets "X-Robots-Tag: noindex"; visitors still see it. A header Discourse already set is left alone.
    def sitewright_noindex_header
      return if !SiteSetting.sitewright_enabled || !SiteSetting.sitewright_noindex
      return if !request.get? || response.headers["X-Robots-Tag"]
      path = request.fullpath.to_s.delete_prefix(Discourse.base_path.to_s)
      response.headers["X-Robots-Tag"] = "noindex" if Sitewright::Noindex.match?(path)
    rescue => e
      Rails.logger.warn("sitewright: noindex header skipped (#{e.class})")
    end
  end

  reloadable_patch { ApplicationController.include(::Sitewright::NoindexHeader) }

  # Discourse calls this after every request; only a GET that ended as "not found" is counted, as a path with no query string.
  Middleware::RequestTracker.register_detailed_request_logger(
    lambda do |env, data|
      next if data[:status] != 404 || env["REQUEST_METHOD"] != "GET"
      next if !SiteSetting.sitewright_enabled || !SiteSetting.sitewright_log_404s
      path = Sitewright::NotFoundLog.clean_path(env["PATH_INFO"])
      Sitewright::NotFoundLog.record(Discourse.redis, path, Time.now.to_i) if path
    rescue => e
      Rails.logger.warn("sitewright: 404 not counted (#{e.class})")
    end,
  )

  Discourse::Application.routes.append { mount Sitewright::App.new, at: "/sitewright/v1" }
end
