require "envy"
Envy.from_file "dev.env.yaml", ".env.yaml", "example.env.yaml", perm: 0o400

require "kemal"
require "json"
require "./langery/db"
require "./langery/auth"
require "./langery/cors"

Kemal.config.env = ENV["SOLHTTP_ENV"]
Kemal.config.powered_by_header = false

module Langery
  VERSION = {{ `shards version #{__DIR__}`.chomp.stringify }}
  Log     = ::Log.for self

  # Misc
  use CorsHandler.new

  error 404 { }

  error 500 { }

  get "/version" do |ctx|
    VERSION
  end

  options "/api/*" do |ctx|
    ctx.response.status_code = 204
    ctx.response.content_type = "application/json"
    nil
  end

  # User endpoints (v0)
  post "/api/v0/login" do |ctx|
    username = ctx.params.body["username"]?
    secret = ctx.params.body["secret"]?
    next Auth.check_login ctx, username, secret
  end

  post "/api/v0/logout" do |ctx|
    next unless Auth.assert_auth ctx
    Session.destroy(ctx)
    ctx.response.content_type = "application/json"
    ctx.response.status_code = 200
    "{}"
  end

  get "/api/v0/me" do |ctx|
    name = Session.username(ctx)
    ctx.response.content_type = "application/json"
    if name
      {name: name}.to_json
    else
      Session.destroy(ctx)
      "null"
    end
  end

  # Store endpoints (v2)
  get "/api/v2/:store/data" do |ctx|
    ctx.response.status = :bad_request
    # TODO: some sort of ctx helper for this?
    store = DB.store?(ctx.params.url["store"]) || next "Invalid store"
    if etag = store.etag
      tag = %(W/"#{etag}")
      ctx.response.headers["ETag"] = tag
      if inm = ctx.request.if_none_match
        candidates = {"*", tag} + Kemal::Utils::CONTENT_CODINGS.map { |c| Kemal::Utils.etag_with_coding(tag, c) }
        if inm.any?(&.in? candidates)
          ctx.response.status = HTTP::Status::NOT_MODIFIED
          ctx.response.close
          next
        end
      end
    end

    ctx.response.status = :ok
    send_file ctx, store.path.to_s, "application/json"
    ctx.response.close
    nil
  end

  def self.upsert_entity(
    ctx : HTTP::Server::Context,
    cls : Entity.class, *,
    find_parent : ((DB::Data, String) -> Parent?)?,
    data_collection : (DB::Data) -> Array(Entity),
    parent_collection : (Parent -> Array(String))?,
  ) forall Entity, Parent
    return unless Auth.assert_auth ctx
    ctx.response.status = :bad_request
    store = DB.store?(ctx.params.url["store"]) || return "Invalid store"
    to_id = ctx.params.body["to"]?
    as_id = ctx.params.body["as"]?
    json = JSON.parse(ctx.params.body["json"]? || return "No JSON content").as_h rescue return "Invalid JSON content"
    if reserved = json.each_key.find(&.in? cls.mapped_json_keys)
      return "Reserved key in JSON content: #{reserved}"
    end

    data = store.load_data!

    if as_id
      entity = data_collection.call(data).find(&.id.== as_id) || return "Invalid as hash"
    elsif find_parent && to_id
      parent = find_parent.call(data, to_id) || return "Invalid to hash"
      entity = Entity.new
      data_collection.call(data) << entity
      if parent_collection
        parent_collection.call(parent) << entity.id
      end
      parent.touch!
    elsif find_parent
      return "One of to or as has to be provided"
    else
      entity = Entity.new
      data_collection.call(data) << entity
    end

    entity.json_unmapped = json
    entity.touch!

    store.write_data! data

    ctx.response.content_type = "application/json"
    ctx.response.status = :ok
    entity.to_json
  end

  post "/api/v2/:store/section" do |ctx|
    upsert_entity(ctx, DB::Section,
      find_parent: ->(data : DB::Data, id : String) { data.find_sectionable(&.id.== id) },
      data_collection: ->(data : DB::Data) { data.sections },
      parent_collection: ->(parent : DB::Sectionable) { parent.sections }
    )
  end

  post "/api/v2/:store/meaning" do |ctx|
    upsert_entity(ctx, DB::Meaning,
      find_parent: ->(data : DB::Data, id : String) { data.words.find(&.id.== id) },
      data_collection: ->(data : DB::Data) { data.meanings },
      parent_collection: ->(parent : DB::Word) { parent.meanings }
    )
  end

  post "/api/v2/:store/word" do |ctx|
    upsert_entity(ctx, DB::Word,
      find_parent: nil,
      data_collection: ->(data : DB::Data) { data.words },
      parent_collection: nil
    )
  end

  delete "/api/v2/:store/section/:id" do |ctx|
    next unless Auth.assert_auth ctx
    ctx.response.status = :bad_request
    store = DB.store?(ctx.params.url["store"]) || next "Invalid store"
    id = ctx.params.url["id"]? || next "No id"

    data = store.load_data!
    DB::Section.cascade_delete id, data
    store.write_data! data

    ctx.response.content_type = "application/json"
    ctx.response.status = :ok
    "{}"
  end

  delete "/api/v2/:store/meaning/:id" do |ctx|
    next unless Auth.assert_auth ctx
    ctx.response.status = :bad_request
    store = DB.store?(ctx.params.url["store"]) || next "Invalid store"
    id = ctx.params.url["id"]? || next "No id"

    data = store.load_data!
    DB::Meaning.cascade_delete id, data
    store.write_data! data

    ctx.response.content_type = "application/json"
    ctx.response.status = :ok
    "{}"
  end

  delete "/api/v2/:store/word/:id" do |ctx|
    next unless Auth.assert_auth ctx
    ctx.response.status = :bad_request
    store = DB.store?(ctx.params.url["store"]) || next "Invalid store"
    id = ctx.params.url["id"]? || next "No id"

    data = store.load_data!
    DB::Word.cascade_delete id, data
    store.write_data! data

    ctx.response.content_type = "application/json"
    ctx.response.status = :ok
    "{}"
  end

  post "/api/v2/:store/config/:key" do |ctx|
    next unless Auth.assert_auth ctx
    ctx.response.status = :bad_request
    store = DB.store?(ctx.params.url["store"]) || next "Invalid store"
    key = ctx.params.url["key"]? || next "No key"
    content = JSON.parse(ctx.request.body || next "No content") rescue next "Invalid content"

    data = store.load_data!
    data.config[key] = content
    store.write_data! data

    ctx.response.content_type = "application/json"
    ctx.response.status = :ok
    "{}"
  end

  post "/api/v2/:store/word/:id/layout" do |ctx|
    next unless Auth.assert_auth ctx
    ctx.response.status = :bad_request
    store = DB.store?(ctx.params.url["store"]) || next "Invalid store"
    id = ctx.params.url["id"]? || next "No id"
    json = DB::Word::Layout.from_json(ctx.params.body["json"]? || next "No JSON content") rescue next "Invalid JSON content"

    data = store.load_data!

    word = data.words.find(&.id.== id) || next "Word does not exist"
    used_sections = Set(String).new
    used_sections.concat word.sections
    used_sections.concat word.meanings.each.map { |mid| data.meanings.find(&.id.== mid).not_nil! }.flat_map(&.sections)
    used_meanings = Set(String).new word.meanings
    json_sections_array = json.sections + json.meanings.flat_map(&.sections)
    json_sections = Set(String).new json_sections_array
    next "Layout contains duplicate sections" unless json_sections_array.size == json_sections.size
    next "Layout sections do not match" unless json_sections == used_sections
    json_meanings_array = json.meanings.map(&.hash)
    json_meanings = Set(String).new json_meanings_array
    next "Layout contains duplicate meanings" unless json_meanings_array.size == json_meanings.size
    next "Layout meanings do not match" unless json_meanings == used_meanings

    word.meanings = json_meanings_array
    word.sections = json.sections
    json.meanings.each do |m|
      data.meanings.find(&.id.== m.hash).not_nil!.sections = m.sections
    end

    store.write_data! data

    ctx.response.content_type = "application/json"
    ctx.response.status = :ok
    "{}"
  end
end

Log.setup do |c|
  backend = Log::IOBackend.new
  c.bind "*", :trace, backend
end

Langery::DB.initialize_stores_from_disk

Kemal.run
