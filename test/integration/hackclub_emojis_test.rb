# frozen_string_literal: true

require "test_helper"

class HackclubEmojisTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user(username: "bramric")
    sign_in_as(@user)
  end

  test "devlogs render valid emoji codes as safe, decorative images" do
    project = create_project(user: @user, hackatime_names: %w[thing])
    project.hackatime_links.first.update!(counted_seconds: 8.hours.to_i)
    post project_devlogs_path(project), params: {
      devlog: { body: "A :sob: and :not an emoji: <script>alert(1)</script>" }
    }

    assert_redirected_to project_path(project)
    follow_redirect!

    assert_select ".devlog-body img.hackclub-emoji[src='https://emoji.hackclub.community/:sob'][alt=''][aria-hidden='true'][width='20'][height='20']", count: 1
    assert_select ".devlog-body", text: /:not an emoji:/ 
    assert_select ".devlog-body script", count: 0
  end

  test "profile bio and tagline render valid emoji codes" do
    patch profile_settings_path, params: {
      user: { tagline: "Making :party-parrot:", bio: "I :sob: at the bugs." }
    }

    get profile_path(@user.username)

    assert_select ".profile-card__tagline img.hackclub-emoji[src='https://emoji.hackclub.community/:party-parrot']", count: 1
    assert_select ".profile-card__bio img.hackclub-emoji[src='https://emoji.hackclub.community/:sob']", count: 1
  end
end
