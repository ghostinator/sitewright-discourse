# frozen_string_literal: true

# Runs without Discourse: ruby test/run.rb   (the parts that need the forum are only syntax-checked, see README)
$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
module ::Sitewright; end
require "sitewright/signature"
require "sitewright/not_found_log"
require "sitewright/noindex"

$fail = 0
def check(name)
  ok = yield
  puts "#{ok ? "ok  " : "FAIL"} #{name}"
  $fail += 1 unless ok
rescue => e
  puts "FAIL #{name}: #{e.class} #{e.message}"
  $fail += 1
end

S = Sitewright
SECRET = "0123456789abcdef" * 4

# The value below was made by Sitewright's PHP (SiteSync::sign) for these exact inputs.
check("signature matches the PHP test vector") do
  S::Signature.sign(SECRET, "get", "/sitewright/v1/404s", 1_700_000_000, "00112233445566778899aabb", '{"a":1}') ==
    "417e1fd0270b03491ad60f07ba235e909881aab37b931bcfe59c2658cdc7396f"
end

def header(sig, t = 1_700_000_000, n = "00112233445566778899aabb")
  "t=#{t},n=#{n},s=#{sig}"
end

good = S::Signature.sign(SECRET, "GET", "/sitewright/v1/status", 1_700_000_000, "00112233445566778899aabb", "")

def msg(**kw)
  S::Signature.verify!(**{ secret: SECRET, method: "GET", route: "/sitewright/v1/status", body: "", now: 1_700_000_100 }.merge(kw))
  nil
rescue S::Signature::Error => e
  e.message
end

check("a correct signature gives the nonce") do
  S::Signature.verify!(secret: SECRET, method: "GET", route: "/sitewright/v1/status", header: header(good), body: "", now: 1_700_000_100) ==
    "00112233445566778899aabb"
end
check("a wrong route, method, body or secret is a bad signature") do
  [{ route: "/sitewright/v1/404s" }, { method: "POST" }, { body: "x" }, { secret: "f" * 64 }].all? { |kw| msg(header: header(good), **kw) == "Bad signature" }
end
check("an old or future signature is stale; garbage and a short secret are bad") do
  msg(header: header(good), now: 1_700_000_400) == "Stale signature" && msg(header: header(good), now: 1_699_999_000) == "Stale signature" &&
    msg(header: "nonsense") == "Bad signature" && msg(header: nil) == "Bad signature" && msg(header: header(good), secret: "short") == "Bad signature"
end

check("noindex rules: only paths, * wildcard, limits") do
  r = S::Noindex.clean(["/a/*", "x", "/ok?lang=*", "/" + "a" * 400, "/*/*/*/*/*/*", "/c\u0001", 5, "/a/*"])
  r == ["/a/*", "/ok?lang=*"] && S::Noindex.clean("nope") == [] && S::Noindex.clean((1..300).map { |i| "/p#{i}" }).size == 200
end
check("noindex: the rules Sitewright documents (a leading *) survive clean and then match") do
  rules = S::Noindex.clean(["*lang=*", "/tag/*", "has space/x", "*"])
  rules == ["*lang=*", "/tag/*", "*"] && S::Noindex.matches?(rules, "/t/hello/12?lang=fr") && S::Noindex.matches?(rules, "/tag/x")
end
check("noindex matching: anchored, query-aware, a path rule ignores the query") do
  rules = ["*lang=*", "/tag/*", "/exact"]
  S::Noindex.matches?(rules, "/t/hello/12?lang=fr") && S::Noindex.matches?(rules, "/tag/x") && S::Noindex.matches?(rules, "/exact?x=1") &&
    !S::Noindex.matches?(rules, "/exactly") && !S::Noindex.matches?(rules, "/t/hello/12") && !S::Noindex.matches?(["/a?x=1"], "/a")
end
check("noindex: a hostile pattern and a long path finish quickly") do
  t = Time.now
  S::Noindex.matches?(["/*a*a*a*a*b"], "/" + "a" * 2000)
  Time.now - t < 1
end

check("404 paths: control characters removed, long cut, own routes and non-paths ignored") do
  S::NotFoundLog.clean_path("/old/page\u0000x\n") == "/old/pagex" && S::NotFoundLog.clean_path("x").nil? &&
    S::NotFoundLog.clean_path("/sitewright/v1/status").nil? && S::NotFoundLog.clean_path("/" + "a" * 500).length == 200
end

class FakeRedis
  def initialize
    @s = {}
    @z = Hash.new { |h, k| h[k] = {} }
    @h = Hash.new { |h, k| h[k] = {} }
  end

  def incr(k) = (@s[k] = @s[k].to_i + 1)
  def get(k) = @s[k]&.to_s
  def zadd(k, score, m) = @z[k][m] = score
  def hincrby(k, f, n) = @h[k][f] = @h[k][f].to_i + n
  def hset(k, f, v) = @h[k][f] = v
  def hget(k, f) = @h[k][f]
  def zcard(k) = @z[k].size
  def zrange(k, a, b) = @z[k].sort_by { |_, s| s }.map(&:first)[a..b]
  def zrem(k, ms) = ms.each { |m| @z[k].delete(m) }
  def hdel(k, fs) = fs.each { |f| @h[k].delete(f) }
  def expire(*) = true

  def zrangebyscore(k, min, _max, limit:, with_scores:)
    lo = min.delete("(").to_i
    @z[k].select { |_, s| s > lo }.sort_by { |_, s| s }.drop(limit[0]).first(limit[1]).map { |m, s| [m, s] }
  end
end

check("404 log: counts hits, pages by cursor") do
  r = FakeRedis.new
  %w[/a /b /a /c].each_with_index { |p, i| S::NotFoundLog.record(r, p, 1_700_000_000 + i) }
  all = S::NotFoundLog.since(r, 0, 500)
  a = all[:items].find { |i| i[:uri] == "/a" }
  first = S::NotFoundLog.since(r, 0, 2)
  second = S::NotFoundLog.since(r, first[:max_seq], 2)
  a[:hits] == 2 && a[:last_seen] == "2023-11-14 22:13:22" && all[:items].map { |i| i[:uri] } == %w[/b /a /c] && all[:max_seq] == 4 &&
    first[:items].size == 2 && first[:max_seq] == first[:items].last[:seq] && second[:items].map { |i| i[:uri] } == %w[/c] && second[:max_seq] == 4
end
check("404 log: the oldest paths are dropped past the cap") do
  r = FakeRedis.new
  (S::NotFoundLog::MAX + 20).times { |i| S::NotFoundLog.record(r, "/p#{i}", 1) }
  r.zcard("sitewright:404:z") == S::NotFoundLog::MAX && r.hget("sitewright:404:h", "/p0").nil? && r.hget("sitewright:404:h", "/p519") == 1
end

puts $fail.zero? ? "ALL OK" : "#{$fail} FAILED"
exit($fail.zero? ? 0 : 1)
