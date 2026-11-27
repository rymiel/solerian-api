class Langery::CorsHandler
  include HTTP::Handler
  ORIGINS = ENV["CORS_ORIGINS"].split(",")

  def call(context : HTTP::Server::Context)
    origin = context.request.headers["Origin"]?
    if origin && (origin.in?(ORIGINS) || ORIGINS.includes?("*"))
      context.response.headers["Access-Control-Allow-Origin"] = origin
      context.response.headers["Access-Control-Allow-Headers"] = "X-Solerian-Client, X-Langery-Client"
      context.response.headers["Access-Control-Allow-Credentials"] = "true"
      context.response.headers["Access-Control-Allow-Methods"] = "GET, POST, PUT, PATCH, DELETE"
    end
    call_next context
  end
end
