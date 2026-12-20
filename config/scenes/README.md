# Writing a cutscene

A cutscene is one YAML file in this directory. No Ruby required to add one.

## 1. Write the file

`config/scenes/tavern.yml`

```yaml
title: The tavern

cast:
  keeper:
    name: The Keeper
    portrait: /portraits/cecil.png   # a file in public/
    alt: "{{ name }}, pouring"        # optional; omit for decorative art
    side: npc                         # npc (left) or you (right)
    voice: talk                       # optional; a key from ApplicationHelper::SOUNDS for the typing blip
  you:
    name: You
    portrait: /portraits/unknown.svg
    side: you

backgrounds:
  bar: /backgrounds/bar.webp
  train: /backgrounds/train.mp4   # an .mp4 plays as a muted loop, with train.webp as its poster

scenes:
  arrival:
    background: bar
    focus: left                       # optional; left or right edge of a wide backdrop
    fade_in: true                     # optional; opens from black and holds the first line back a moment
    ambience: train                   # optional; a key from ApplicationHelper::SOUNDS looped under the scene
    lines:
      - speaker: keeper
        text: You look like you have walked a way, <strong>{{ name }}</strong>.
      - speaker: you
        as: "???"                    # optional; the name shown for this line instead of the speaker's
        background: train            # optional; moves the scene from here on
        focus: right                 # optional; pans a wide backdrop to that edge from here on
        hold_at: 0.1                 # optional; once a video backdrop next passes that second, it slows to a stop
        text: Further than I meant to.
        choices:                     # optional; offered after this line, then the next line plays whichever is picked
          - say: I lost track.
          - say: Who is asking?
    choices:                          # optional; shown after the last line
      - say: A drink, then.
        reply: Sit down before you fall down.
        field: user_calling           # optional: DOM id of a form field to fill
        value: Wayfinder
        submit: calling               # optional: DOM id of a form submitted once the scene ends
```

`beats` (single lines the app reaches for on its own) and `fragments` (sentences
it picks between) are both optional. See `onboarding.yml`.

## 2. Play it

```erb
<% script = Dialogue.scenario("tavern").starring(you: { name: "@#{current_user.username}" }) %>
<% cutscene = script.scene("arrival") %>

<%= render Ui::SceneComponent.new(background_url: cutscene.background_url, focus: cutscene.focus,
      fade_in: cutscene.fade_in?, ambience: cutscene.ambience,
      npc: script.character(:keeper), you: script.character(:you)) do |stage| %>
  <% stage.play cutscene, name: "@#{current_user.username}" %>

  <%# optional: what the scene asks for once the talking is done, in a panel over the scene %>
  <% stage.with_prompt do %>
    <%= render Ui::ButtonComponent.new(:primary, size: :lg, label: "Onward", href: root_path) %>
  <% end %>

  <%# or, for a short form, inside the dialogue box itself (takes precedence over the panel) %>
  <% stage.with_ask do %>
    <%= form_with url: root_path do |f| %><%= f.text_field :name %><% end %>
  <% end %>
<% end %>
```

The controller rendering it wants `full_bleed? = true` and `footer? = false`; a
scene is a screen, not a section.

## Notes

- `{{ placeholders }}` come from the bindings passed to `play` / `lines` /
  `beat` / `fragment`, and are escaped. A placeholder nobody filled in raises.
- Markup in the file renders as written. It is source, not user input.
- `starring` recasts a copy, so it is safe per request.
- A name no file uses raises `Dialogue::MissingKey` rather than rendering blank.
- Dev and test re-read the file on every load; production caches it.
- Branching ("say this if X") stays in Ruby. Put the alternatives under
  `fragments` and let the caller choose which one to pass in.
