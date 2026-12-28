# frozen_string_literal: true

# Answers like HCB's v4 API (app/controllers/api/v4/card_grants_controller.rb in hackclub/hcb) and keeps the grants.
class FakeHcb
  JSON_HEADERS = { "Content-Type" => "application/json" }.freeze
  BASE = "https://hcb.hackclub.com/api/v4"

  attr_reader :grants, :writes, :refreshes
  attr_accessor :balance_cents, :lose_answers, :keep_merchant_lock, :keep_pre_authorization, :refresh_answer, :list_status

  def initialize(test)
    @grants = []
    @writes = []
    @refreshes = []
    @balance_cents = 1_000_000
    @keep_merchant_lock = true
    @keep_pre_authorization = true
    @list_status = 200
    path = %r{\A#{Regexp.escape(BASE)}/}
    test.stub_request(:any, path).to_return { |request| answer(request) }
  end

  def grant = grants.sole

  def paid_cents = grants.sum { it["amount_cents"] }

  private

  def answer(request)
    path = request.uri.path.delete_prefix("/api/v4")
    return refresh(request) if path == "/oauth/token"

    body = request.body.present? ? JSON.parse(request.body) : {}
    writes << [ request.method, path, body ] unless request.method == :get
    case [ request.method, path ]
    in [ :get, "/organizations/ysws-voyage/card_grants" ]
      list_status == 200 ? json(200, grants.reverse) : json(list_status, { error: "not_authorized" })
    in [ :post, "/organizations/ysws-voyage/card_grants" ] then create(body)
    in [ :post, %r{\A/card_grants/(.+)/topup\z} ] then top_up(find(path.split("/")[2]), body)
    in [ :patch, _ ]
      grant = find(path.split("/")[2])
      grant.merge!("purpose" => body["purpose"], "merchant_lock" => lock(body))
      json(200, grant)
    in [ :get, _ ] then json(200, find(path.split("/")[2]))
    end
  end

  def find(id) = grants.find { it["id"] == id }

  def lock(body) = keep_merchant_lock ? body["merchant_lock"].to_s.split(",") : []

  def create(body)
    return json(422, invalid("Purpose is too long (maximum is 30 characters)")) if body["purpose"].length > 30
    return short_of_money(422) if body["amount_cents"] > balance_cents

    self.balance_cents -= body["amount_cents"]
    grants << { "id" => "cdg_#{SecureRandom.alphanumeric(6)}", "created_at" => Time.current.iso8601(3),
                "amount_cents" => body["amount_cents"], "merchant_lock" => lock(body), "purpose" => body["purpose"],
                "pre_authorization_required" => keep_pre_authorization && body["pre_authorization_required"] == true,
                "email" => body["email"].strip.downcase, "status" => "active" }
    written(json(201, grants.last))
  end

  def top_up(grant, body)
    return short_of_money(400) if body["amount_cents"] > balance_cents

    self.balance_cents -= body["amount_cents"]
    grant["amount_cents"] += body["amount_cents"]
    written(json(200, grant))
  end

  def written(response)
    raise Net::ReadTimeout if lose_answers

    response
  end

  def refresh(request)
    refreshes << URI.decode_www_form(request.body).to_h["refresh_token"]
    refresh_answer || json(200, { access_token: "access-#{refreshes.size}", refresh_token: "refresh-#{refreshes.size}",
                                  expires_in: 7200 })
  end

  def short_of_money(status) = json(status, invalid("You don't have enough money to make this disbursement."))

  def invalid(message) = { error: "invalid_operation", messages: [ message ] }

  def json(status, body) = { status: status, body: body.to_json, headers: JSON_HEADERS }
end
