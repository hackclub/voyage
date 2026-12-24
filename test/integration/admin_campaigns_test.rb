# frozen_string_literal: true

require "test_helper"

class AdminCampaignsTest < ActionDispatch::IntegrationTest
  setup { sign_in_as create_user(admin: true) }

  test "creating a campaign with steps and merch through the form" do
    post admin_campaigns_path, params: {
      campaign: {
        region_id: 1, title: "The Kiverian Road", description: "A road.",
        gem_reward: 2, badge_name: "Roadwalker", badge_glyph: "⚑", badge_rarity: "rare",
        merch_name: "Road patch", merch_description: "A patch.", merch_image: screenshot_upload,
        steps_attributes: {
          "0" => { position: 1, kind: "ship_project", requirement: 1, descriptor: "Ship a project" },
          "1" => { position: 2, kind: "ship_project", requirement: 1, descriptor: "Ship another" },
          "2" => { position: "", kind: "", requirement: 1, descriptor: "" }
        }
      }
    }

    campaign = Campaign.sole
    assert_redirected_to edit_admin_campaign_path(campaign)
    assert_equal 2, campaign.steps.count
    assert_equal "Road patch", campaign.reward_item.name
    assert campaign.reward_item.campaign_only?
    assert campaign.reward_item.image.attached?
    assert_not campaign.published?
  end

  test "a campaign with one path can't be published" do
    campaign = Campaign.create!(region_id: 1, title: "The Kiverian Road", description: "A road.",
                                paths_attributes: [ { key: "only", position: 1, name: "The only road" } ])
    post publish_admin_campaign_path(campaign)
    assert_not campaign.reload.published?
    follow_redirect!
    assert_select ".toast-stack", text: /A fork needs at least two paths/
  end

  test "the campaign and each path save their NPC name, portrait and lines" do
    post admin_campaigns_path, params: {
      campaign: {
        region_id: 1, title: "Merino Fields", description: "Sheep.", lore: "Shearing season's close!",
        lore_finish: "The valley's talking about you!", npc_name: "  Fenn ", npc_portrait: screenshot_upload,
        paths_attributes: { "0" => { position: 1, name: "Weaver", description: "Leave a mark!", npc_name: "Odile",
                                     npc_portrait: screenshot_upload } }
      }
    }
    campaign = Campaign.sole
    assert_redirected_to edit_admin_campaign_path(campaign)
    assert_equal [ "Fenn", "The valley's talking about you!" ], [ campaign.npc_name, campaign.lore_finish ]
    assert campaign.npc_portrait.attached?
    assert_equal "Odile", campaign.paths.sole.npc_name
    assert campaign.paths.sole.npc_portrait.attached?

    get edit_admin_campaign_path(campaign)
    assert_select "input[name='campaign[npc_name]'][value='Fenn']"
    assert_select "input[name='campaign[paths_attributes][0][npc_name]'][value='Odile']"

    patch admin_campaign_path(campaign), params: { campaign: { npc_name: "" } }
    assert_nil campaign.reload.npc_name
    assert campaign.npc_portrait.attached?, "a blank file field keeps the portrait"

    campaign.npc_portrait.attach(io: StringIO.new("x" * 3.megabytes), filename: "big.png", content_type: "image/png")
    assert_not campaign.valid?
    assert_includes campaign.errors[:npc_portrait].to_sentence, "smaller than 2MB"
  end

  test "paths and step rewards round-trip through the form, and publishing checks every path" do
    sign_in_as create_user(role: :super_admin)
    post admin_campaigns_path, params: {
      campaign: {
        region_id: 1, title: "The Kiverian Road", description: "A road.",
        gem_reward: 2, badge_name: "Roadwalker", badge_glyph: "⚑", badge_rarity: "rare",
        merch_name: "Road patch", merch_description: "A patch.", merch_image: screenshot_upload,
        paths_attributes: {
          "0" => { position: 1, name: "The low road", description: "Short." },
          "1" => { position: 2, name: "The high road" },
          "2" => { position: "", name: "", description: "" }
        },
        steps_attributes: {
          "0" => { position: 1, kind: "ship_project", requirement: 1, descriptor: "Ship a project",
                   gems: 1, prize: "profile_frame:brass" },
          "1" => { position: 2, kind: "ship_project", requirement: 1, descriptor: "Ship another" }
        }
      }
    }
    campaign = Campaign.sole
    assert_redirected_to edit_admin_campaign_path(campaign)
    assert_equal [ "The low road", "The high road" ], campaign.paths.map(&:name)
    assert_equal 1, campaign.steps.first.gems
    assert_equal "Brass Ring frame", campaign.steps.first.prize_entry.name

    low, high = campaign.paths.to_a
    first, last = campaign.steps.to_a
    patch admin_campaign_path(campaign), params: {
      campaign: { steps_attributes: {
        "0" => { id: first.id, descriptor: first.descriptor, prize: "avatar_part:headwear/1" }
      } }
    }
    assert_response :unprocessable_entity
    assert_select "[role=alert]", text: /prize/i

    post publish_admin_campaign_path(campaign)
    assert_not campaign.reload.published?
    follow_redirect!
    assert_select ".toast-stack", text: /Every path needs at least one step/

    patch admin_campaign_path(campaign), params: {
      campaign: { steps_attributes: {
        "0" => { id: first.id, descriptor: first.descriptor, path_key: low.id.to_s },
        "1" => { id: last.id, kind: "write_devlogs", descriptor: last.descriptor, path_key: high.id.to_s }
      } }
    }
    assert_redirected_to edit_admin_campaign_path(campaign)

    post publish_admin_campaign_path(campaign)
    assert_not campaign.reload.published?
    follow_redirect!
    assert_select ".toast-stack", text: /at least one ship-a-project step on every path/

    patch admin_campaign_path(campaign), params: {
      campaign: { paths_attributes: { "0" => { id: low.id, name: low.name, _destroy: "1" } } }
    }
    assert_response :unprocessable_entity
    assert_select "[role=alert]", text: /can't be removed while it has steps/
    assert low.reload.persisted?

    get edit_admin_campaign_path(campaign)
    assert_response :success
    assert_select "ol[data-path-key='#{low.id}'] input[name$='[path_key]'][value='#{low.id}']"
    assert_select "select[name*='[prize]'] optgroup[label='Profile frames'] option[selected][value='profile_frame:brass']"
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/admin_campaign_paths.html"), response.body)
  end

  test "a saved path and the saved steps on it are removed in one submit" do
    campaign = Campaign.create!(region_id: 1, title: "The Kiverian Road", description: "A road.")
    low, high = [ "The low road", "The high road" ].each_with_index.map do |name, index|
      campaign.paths.create!(name: name, position: index + 1)
    end
    on_low = campaign.steps.create!(position: 1, kind: :ship_project, descriptor: "Low step", path: low)
    on_high = campaign.steps.create!(position: 2, kind: :ship_project, descriptor: "High step", path: high)

    patch admin_campaign_path(campaign), params: {
      campaign: { paths_attributes: { "0" => { id: low.id, key: low.id.to_s, name: low.name, _destroy: "1" },
                                      "1" => { id: high.id, key: high.id.to_s, name: high.name, _destroy: "1" } },
                  steps_attributes: { "0" => { id: on_low.id, descriptor: on_low.descriptor, path_key: low.id.to_s,
                                               _destroy: "1" },
                                      "1" => { id: on_high.id, descriptor: on_high.descriptor, path_key: high.id.to_s,
                                               _destroy: "1" } } }
    }
    assert_redirected_to edit_admin_campaign_path(campaign)
    assert_empty campaign.reload.paths
    assert_empty campaign.steps
  end

  test "new paths and the steps on them save in one submit, and paths can swap places" do
    post admin_campaigns_path, params: {
      campaign: {
        region_id: 1, title: "The Kiverian Road", description: "A road.",
        paths_attributes: {
          "0" => { key: "new-1", position: 1, name: "The low road" },
          "1" => { key: "new-2", position: 2, name: "The high road" }
        },
        steps_attributes: {
          "0" => { position: 1, kind: "ship_project", requirement: 1, descriptor: "Start", path_key: "" },
          "1" => { position: 2, kind: "ship_project", requirement: 1, descriptor: "Low", path_key: "new-1" },
          "2" => { position: 3, kind: "ship_project", requirement: 1, descriptor: "Low again", path_key: "new-1" },
          "3" => { position: 4, kind: "ship_project", requirement: 1, descriptor: "High", path_key: "new-2" },
          "4" => { position: 5, kind: "ship_project", requirement: 1, descriptor: "End", path_key: "" }
        }
      }
    }
    campaign = Campaign.sole
    assert_redirected_to edit_admin_campaign_path(campaign)
    low, high = campaign.paths.to_a
    assert_equal [ "Low", "Low again" ], campaign.steps_on(low).map(&:descriptor)
    assert_equal [ "High" ], campaign.steps_on(high).map(&:descriptor)
    assert_equal [ "Start" ], campaign.steps_before_fork.map(&:descriptor)
    assert_equal [ "End" ], campaign.steps_after_fork.map(&:descriptor)

    patch admin_campaign_path(campaign), params: {
      campaign: { paths_attributes: {
        "0" => { id: low.id, key: low.id.to_s, position: 2, name: low.name },
        "1" => { id: high.id, key: high.id.to_s, position: 1, name: high.name }
      } }
    }
    assert_redirected_to edit_admin_campaign_path(campaign)
    assert_equal [ "The high road", "The low road" ], campaign.reload.paths.map(&:name)

    patch admin_campaign_path(campaign), params: {
      campaign: { paths_attributes: { "0" => { id: low.id, key: low.id.to_s, position: 2, name: "" } } }
    }
    assert_response :unprocessable_entity
    assert_select "[role=alert]", text: /name/i
  end

  test "step gems are capped over the shared steps plus the costliest path, and steps never pay coins" do
    sign_in_as create_user(role: :super_admin)
    campaign = Campaign.create!(region_id: 1, title: "The Kiverian Road", description: "A road.",
                                paths_attributes: [ { key: "low", position: 1, name: "Low" },
                                                    { key: "high", position: 2, name: "High" } ])
    low, high = campaign.paths.to_a
    shared = campaign.steps.create!(position: 1, kind: :ship_project, descriptor: "Ship", gems: 5)
    on_low = campaign.steps.create!(position: 2, kind: :ship_project, descriptor: "Low ship", path: low, gems: 5)
    on_high = campaign.steps.create!(position: 3, kind: :ship_project, descriptor: "High ship", path: high, gems: 5)
    high_extra = campaign.steps.create!(position: 4, kind: :ship_project, descriptor: "High ship again", path: high)

    patch admin_campaign_path(campaign), params: { campaign: { steps_attributes: {
      "0" => { id: high_extra.id, descriptor: high_extra.descriptor, gems: 1 }
    } } }
    assert_response :unprocessable_entity
    assert_select "body", text: /Step gems can't exceed 10 for the shared steps plus the costliest path \(currently 11\)/
    assert_equal 0, high_extra.reload.gems

    patch admin_campaign_path(campaign), params: { campaign: { steps_attributes: {
      "0" => { id: on_high.id, descriptor: on_high.descriptor, gems: 1 },
      "1" => { id: high_extra.id, descriptor: high_extra.descriptor, gems: 4, coins: 50 }
    } } }
    assert_redirected_to edit_admin_campaign_path(campaign)
    assert_equal [ [ 1, 0 ], [ 4, 0 ] ], [ on_high, high_extra ].map { [ it.reload.gems, it.coins ] }

    assert_not CampaignStep.new(campaign: campaign, position: 5, kind: :ship_project, descriptor: "Paid", coins: 1).valid?

    on_low.update_columns(gems: 10)
    patch admin_campaign_path(campaign), params: { campaign: { title: "The Kiverian Road, again" } }
    assert_redirected_to edit_admin_campaign_path(campaign), "a campaign already over the cap still saves other edits"
  end

  test "a plain admin can't set step gems, and their edits keep the saved values" do
    campaign = Campaign.create!(region_id: 1, title: "The Kiverian Road", description: "A road.")
    step = campaign.steps.create!(position: 1, kind: :ship_project, descriptor: "Ship", gems: 1)

    get edit_admin_campaign_path(campaign)
    assert_select "input[name='campaign[steps_attributes][0][coins]']", count: 0
    assert_select "input[name='campaign[steps_attributes][0][gems]'][disabled]"
    assert_select "body", text: /Only super admins can change step gems\./
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/admin_campaign_step_rewards_plain_admin.html"), response.body)

    patch admin_campaign_path(campaign), params: { campaign: { steps_attributes: {
      "0" => { id: step.id, descriptor: "Ship it", gems: 5 },
      "1" => { position: 2, kind: "ship_project", requirement: 1, descriptor: "Ship again", gems: 5 }
    } } }
    assert_redirected_to edit_admin_campaign_path(campaign)
    assert_equal [ [ "Ship it", 1 ], [ "Ship again", 0 ] ],
                 campaign.steps.reload.map { [ it.descriptor, it.gems ] }
  end

  test "the index lists every region and new opens the region's existing campaign" do
    campaign = Campaign.create!(region_id: 2, title: "The Climb", description: "Up.")

    get admin_campaigns_path
    assert_response :success
    WorldMap::STATES.each { |region| assert_select "h3", text: region["fullName"] }
    assert_select "a[href=?]", edit_admin_campaign_path(campaign)
    assert_select "a[href=?]", new_admin_campaign_path(region_id: 1)

    get new_admin_campaign_path(region_id: 2)
    assert_redirected_to edit_admin_campaign_path(campaign)

    get new_admin_campaign_path
    assert_redirected_to admin_campaigns_path
  end

  test "a campaign with enrollments cannot be destroyed" do
    campaign = Campaign.create!(region_id: 1, title: "The Road", description: "A road.")
    CampaignEnrollment.create!(campaign: campaign, user: create_user, status: :active,
                               started_at: Time.current)

    delete admin_campaign_path(campaign)
    assert campaign.reload.persisted?
  end

  test "a merch error on create saves nothing, so fixing it and resubmitting works" do
    params = {
      region_id: 1, title: "The Kiverian Road", description: "A road.",
      merch_name: "x" * 121, merch_description: "A patch.",
      steps_attributes: { "0" => { position: 1, kind: "ship_project", requirement: 1, descriptor: "Ship a project" } }
    }
    post admin_campaigns_path, params: { campaign: params }
    assert_response :unprocessable_content
    assert_select ".field-errors, [role=alert], .toast-stack, body", text: /Merch: Name is too long/
    assert_equal 0, Campaign.count

    post admin_campaigns_path, params: { campaign: params.merge(merch_name: "Road patch") }
    assert_redirected_to edit_admin_campaign_path(Campaign.sole)
  end

  test "a shop item a published campaign hands out can't be removed until the campaign is unpublished" do
    campaign = create_published_campaign
    item = campaign.reward_item

    delete admin_shop_item_path(item)
    assert_not item.reload.removed?
    assert_match(/The Kiverian Road uses it as a prize/, flash[:alert])

    campaign.unpublish!
    delete admin_shop_item_path(item)
    assert item.reload.removed?
  end

  test "edits to a published campaign can't break what publishing checked" do
    campaign = create_published_campaign
    other, ship = campaign.steps.to_a

    patch admin_campaign_path(campaign), params: { campaign: {
      steps_attributes: { "0" => { id: other.id, kind: "write_devlogs" } }
    } }
    assert_redirected_to edit_admin_campaign_path(campaign), "one ship step is enough"
    assert other.reload.write_devlogs?

    patch admin_campaign_path(campaign), params: { campaign: {
      steps_attributes: { "0" => { id: ship.id, kind: "write_devlogs" } }
    } }
    assert_response :unprocessable_content
    assert_includes response.body, "at least one ship-a-project step"
    assert ship.reload.ship_project?
    File.write(Rails.root.join("tmp/screenshots/admin_campaign_published_edit.html"), response.body)

    patch admin_campaign_path(campaign), params: { campaign: { title: "A new name" } }
    assert_equal "A new name", campaign.reload.title
  end
end
