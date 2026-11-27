require "openssl/hmac"
require "crypto/subtle"
require "base64"
require "http/cookie"

module Langery::Session
  extend self
  COOKIE  = "langery_session"
  TIMEOUT = 30.minutes
  SECRET  = ENV["SOLHTTP_SECRET"]
  SECURE  = ENV["SOLHTTP_ENV"] != "debug"

  private def sign(data : String) : String
    OpenSSL::HMAC.hexdigest(:sha256, SECRET, data)
  end

  private def cookie(value : String, expires : Time)
    HTTP::Cookie.new(COOKIE, value, path: "/", expires: expires, http_only: true, secure: SECURE,
      samesite: SECURE ? HTTP::Cookie::SameSite::None : HTTP::Cookie::SameSite::Lax)
  end

  def username(ctx) : String?
    raw = ctx.request.cookies[COOKIE]?.try(&.value) || return nil
    data, _, mac = raw.rpartition('.')
    return nil unless Crypto::Subtle.constant_time_compare(sign(data).to_slice, mac.to_slice)
    name, _, exp = data.rpartition('.')
    return nil if Time.unix(exp.to_i64? || return nil) < Time.utc
    name = Base64.decode_string(name)
    login(ctx, name) # sliding expiry
    name
  end

  def login(ctx, name : String)
    expires = Time.utc + TIMEOUT
    data = "#{Base64.urlsafe_encode(name)}.#{expires.to_unix}"
    ctx.response.cookies << cookie("#{data}.#{sign(data)}", expires)
  end

  def destroy(ctx)
    if ctx.request.cookies.has_key?(COOKIE)
      ctx.response.cookies << cookie("", Time.unix(0))
    end
  end
end
