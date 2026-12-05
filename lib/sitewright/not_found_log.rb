# frozen_string_literal: true

module ::Sitewright
  # Pages that were asked for and not found: a path (no query string, no IP, no user agent), how often, and when. At most MAX paths, kept TTL seconds.
  module NotFoundLog
    KEY = "sitewright:404"
    MAX = 500
    TTL = 30 * 86_400
    MAX_PATH = 200

    def self.clean_path(raw)
      p = raw.to_s.gsub(/[[:cntrl:]]/, "")
      return nil if !p.start_with?("/") || p.start_with?("/sitewright/v1")
      p[0, MAX_PATH]
    end

    def self.record(redis, path, now)
      seq = redis.incr("#{KEY}:seq") # no expiry: a cursor that Sitewright holds must never run ahead of this counter
      redis.zadd("#{KEY}:z", seq, path)
      redis.hincrby("#{KEY}:h", path, 1)
      redis.hset("#{KEY}:t", path, now)
      over = redis.zcard("#{KEY}:z") - MAX
      if over > 0
        old = redis.zrange("#{KEY}:z", 0, over - 1)
        redis.zrem("#{KEY}:z", old)
        redis.hdel("#{KEY}:h", old)
        redis.hdel("#{KEY}:t", old)
      end
      %w[z h t].each { |k| redis.expire("#{KEY}:#{k}", TTL) }
    end

    # Paths changed after +seq+, oldest first, at most +limit+. max_seq is where the next ask starts.
    def self.since(redis, seq, limit)
      limit = limit.to_i.clamp(1, 500)
      rows = redis.zrangebyscore("#{KEY}:z", "(#{seq.to_i}", "+inf", limit: [0, limit], with_scores: true)
      items =
        rows.map do |path, score|
          {
            seq: score.to_i,
            uri: path,
            hits: redis.hget("#{KEY}:h", path).to_i,
            last_seen: Time.at(redis.hget("#{KEY}:t", path).to_i).utc.strftime("%Y-%m-%d %H:%M:%S"),
          }
        end
      max = items.size < limit ? redis.get("#{KEY}:seq").to_i : items.last[:seq]
      { items: items, max_seq: max }
    end
  end
end
