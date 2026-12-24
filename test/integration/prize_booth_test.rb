# frozen_string_literal: true

require "test_helper"

# Ways a purchase could go wrong: made with either flag off; a quantity that is zero, negative (which
# would add shells), over the limit, fractional, text or missing; a cost above the balance; a member who
# can't earn rewards; two purchases at once from one balance; a charge without boats or boats without a charge;
# a stockpile past ten unlaunched boats; a quantity string long enough to be slow to parse.
class PrizeBoothTest < ActionDispatch::IntegrationTest
  BODIES = Rails.root.join("tmp/screenshots/prize-booth")

  setup do
    Flipper.enable(:fairgrounds)
    Flipper.enable(:silver_shells)
    @member = create_user(username: "member")
    give_shells(@member, 150)
    sign_in_as(@member)
    FileUtils.mkdir_p(BODIES)
  end

  teardown do
    Flipper.disable(:fairgrounds)
    Flipper.disable(:silver_shells)
  end

  test "a purchase charges the shells once and adds the boats" do
    get map_region_path("arcade")
    assert_response :success
    assert_select "#arcade-panel-booth form[action=?] input[name=quantity][max='10']", boat_purchases_path
    assert_select ".map-panel__status [data-shell-balance]", text: "150"
    File.write(BODIES.join("booth.html"), response.body)

    post boat_purchases_path, params: { quantity: "2" }
    assert_redirected_to map_region_path("arcade", show: "arcade-panel-booth")
    assert_equal "You bought 2 message boats.", flash[:notice]
    assert_equal [ 30, 2 ], [ @member.shells, @member.reload.message_boats_owned ]
    assert_equal [ -120, "message_boat" ], ShellEntry.last.then { [ it.amount, it.kind ] }
    assert_equal 150, ShellEntry.earned_this_week(@member)

    follow_redirect!
    assert_select "#arcade-panel-booth", text: /Owned: 2/
    assert_select ".map-panel__status [data-shell-balance]", text: "30"
    File.write(BODIES.join("booth-after.html"), response.body)
  end

  test "a bad quantity or a cost above the balance is refused and charges nothing" do
    [ "-1", "1.5", "two", nil ].each do |quantity|
      post boat_purchases_path, params: { quantity: quantity }.compact
      assert_equal "Pick a whole number from 1 to 10.", flash[:alert], quantity.inspect
    end
    [ 0, 11, 1.5, "1" ].each do |quantity|
      assert_raises(MessageBoat::Refused, quantity.inspect) { MessageBoat.buy!(user: @member, quantity: quantity) }
    end

    post boat_purchases_path, params: { quantity: "3" }
    assert_equal "You don't have enough silver shells. It costs 180.", flash[:alert]
    assert_equal [ 150, 0, 1 ], [ @member.shells, @member.reload.message_boats_owned, @member.shell_entries.count ]
  end

  test "purchases stop at ten unlaunched boats" do
    give_shells(@member, 600)
    @member.update_column(:message_boats_owned, 8)
    get map_region_path("arcade")
    assert_select "#arcade-panel-booth input[name=quantity][max='2']"

    post boat_purchases_path, params: { quantity: "3" }
    assert_equal "You can only hold 10 unlaunched boats at once. You have 8 now.", flash[:alert]
    2.times { post boat_purchases_path, params: { quantity: "1" } }
    assert_equal [ 630, 10 ], [ @member.shells, @member.reload.message_boats_owned ]

    post boat_purchases_path, params: { quantity: "1" + "0" * 5000 }
    assert_equal [ 630, 10 ], [ @member.shells, @member.reload.message_boats_owned ]
    follow_redirect!
    assert_select "#arcade-panel-booth form", count: 0
    assert_select "#arcade-panel-booth", text: /You're holding 10 unlaunched boats. Launch one to buy more./
  end

  test "with either flag off nothing is sold" do
    Flipper.disable(:silver_shells)
    get map_region_path("arcade")
    assert_select "#arcade-panel-booth form", count: 0
    assert_select "#arcade-panel-booth", text: /The prize booth is closed right now./
    post boat_purchases_path, params: { quantity: "1" }
    assert_response :not_found

    Flipper.disable(:fairgrounds)
    post boat_purchases_path, params: { quantity: "1" }
    assert_response :not_found
    assert_equal [ 150, 0 ], [ @member.shells, @member.reload.message_boats_owned ]
  end

  test "a member who can't earn rewards can't buy" do
    banned = create_user(username: "banned", hackatime_trust_level: User::HACKATIME_BANNED_LEVEL)
    give_shells(banned, 100)
    refusal = assert_raises(MessageBoat::Refused) { MessageBoat.buy!(user: banned, quantity: 1) }
    assert_equal "Your account can't buy boats right now.", refusal.message
    assert_equal [ 100, 0 ], [ banned.shells, banned.reload.message_boats_owned ]
  end

  test "two purchases at once spend one balance once" do
    results = 2.times.map do
      Thread.new do
        MessageBoat.buy!(user: User.find(@member.id), quantity: 2)
      rescue MessageBoat::Refused => refusal
        refusal
      end
    end.map(&:value)

    assert_equal 1, results.grep(MessageBoat::Refused).size
    assert_equal [ 30, 2 ], [ @member.shells, @member.reload.message_boats_owned ]
  end

  private

  def give_shells(user, amount)
    ShellEntry.create!(user: user, kind: :arcade_reward, amount: amount, week: Quests::Weekly.week_of(Time.current))
  end
end
