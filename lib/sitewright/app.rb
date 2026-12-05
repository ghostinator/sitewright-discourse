# frozen_string_literal: true

require "json"

module ::Sitewright
  # A plain Rack endpoint mounted at /sitewright/v1: it shares no login, CSRF or page filters with the forum. Every answer needs a correct signature (even the version).
  class App
    MAX_BODY = 262_144
    LIMIT = 500

    def call(env)
      return json(404, message: "Not found") if !SiteSetting.sitewright_enabled
      path = env["PATH_INFO"].to_s
      method = env["REQUEST_METHOD"].to_s
      input = env["rack.input"]
      input.rewind if input.respond_to?(:rewind)
      body = input ? input.read(MAX_BODY + 1).to_s : ""
      return json(413, message: "Too large") if body.bytesize > MAX_BODY
      nonce =
        Signature.verify!(
          secret: SiteSetting.sitewright_secret,
          method: method,
          route: "/sitewright/v1#{path}",
          header: env["HTTP_X_SITEWRIGHT_SIGNATURE"],
          body: body,
        )
      # a signature seen before is refused: Sitewright makes a new one for every call
      return json(401, message: "Replay") if !Discourse.redis.set("sitewright:nonce:#{nonce}", "1", nx: true, ex: 600)
      case [method, path]
      when ["GET", "/status"]
        status
      when ["GET", "/404s"]
        not_found(Rack::Request.new(env).params)
      when ["POST", "/noindex"]
        noindex(body)
      else
        json(404, message: "Not found")
      end
    rescue Signature::Error => e
      json(e.status, message: e.message)
    rescue => e
      Rails.logger.warn("sitewright: #{e.class}")
      json(500, message: "Error")
    end

    private

    def status
      json(
        200,
        plugin_version: VERSION,
        discourse_version: Discourse::VERSION::STRING,
        features: { read: !!SiteSetting.sitewright_log_404s, noindex: !!SiteSetting.sitewright_noindex },
      )
    end

    def not_found(params)
      return consent("sitewright_log_404s") if !SiteSetting.sitewright_log_404s
      json(200, NotFoundLog.since(Discourse.redis, params["since_seq"], params["limit"] || LIMIT))
    end

    def noindex(body)
      return consent("sitewright_noindex") if !SiteSetting.sitewright_noindex
      data = JSON.parse(body)
      rules = Noindex.clean(data["rules"])
      PluginStore.set(PLUGIN_NAME, "noindex", { "rules" => rules, "version" => data["version"].to_s[0, 64] })
      Discourse.cache.delete("sitewright:noindex:rules")
      json(200, count: rules.size)
    rescue JSON::ParserError
      json(400, message: "Bad request")
    end

    def consent(setting)
      json(403, code: "sitewright_consent", message: "Turn on #{setting} in this forum's admin settings.")
    end

    def json(status, data)
      [
        status,
        { "Content-Type" => "application/json", "Cache-Control" => "no-store", "X-Robots-Tag" => "noindex" },
        [JSON.generate(data)],
      ]
    end
  end
end
