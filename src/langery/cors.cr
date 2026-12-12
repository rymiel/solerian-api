class Langery::CorsHandler
  include HTTP::Handler
  ORIGINS = ENV["CORS_ORIGINS"].split(",")
  MAX_AGE = 6.hours.total_seconds.to_i.to_s

  def call(context : HTTP::Server::Context)
    origin = context.request.headers["Origin"]?
    if origin && (origin.in?(ORIGINS) || ORIGINS.includes?("*"))
      context.response.headers["Access-Control-Allow-Origin"] = origin
      context.response.headers["Access-Control-Allow-Headers"] = "X-Solerian-Client, X-Langery-Client"
      context.response.headers["Access-Control-Allow-Credentials"] = "true"
      context.response.headers["Access-Control-Allow-Methods"] = "GET, POST, PUT, PATCH, DELETE"
      context.response.headers["Access-Control-Max-Age"] = MAX_AGE
      context.response.headers["Vary"] = "Origin"
    end
    call_next context
  end
end
