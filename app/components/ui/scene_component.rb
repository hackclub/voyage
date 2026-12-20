# frozen_string_literal: true

module Ui
  class SceneComponent < BaseComponent
    FOCUS = %w[left right].freeze

    renders_many :lines, "LineComponent"
    renders_one :prompt
    # Art placed over the backdrop, behind the scrim and sprites.
    renders_one :figure
    # A short form the scene ends on, in a panel beside the dialogue box rather than one over it.
    renders_one :ask
    # Separate slot: nesting the dice inside the step's <form> would be invalid HTML.
    renders_one :alert
    renders_one :aside
    renders_one :hud
    # Shown on the black screen before a fade-in scene opens.
    renders_one :intro
    renders_many :choices, "ChoiceComponent"

    class LineComponent < BaseComponent
      attr_reader :speaker, :character, :side, :background_url, :voice, :focus, :figures, :hold_at, :menu

      # `speaker` is the name shown; `character` is who is really talking, when the line hides that.
      def initialize(speaker:, side: :npc, character: nil, background_url: nil, voice: nil, focus: nil, figures: {},
                     hold_at: nil, menu: nil)
        @speaker = speaker
        @character = character
        @side = side == :you ? :you : :npc
        @background_url = background_url
        @voice = voice
        @focus = focus.to_s if FOCUS.include?(focus.to_s)
        @figures = figures
        @hold_at = hold_at
        @menu = menu
      end

      def call
        tag.div(class: "scene__line", hidden: false, data: {
          scene_target: "line", speaker: speaker, character: character, side: side, background: background_url,
          voice: voice, focus: focus, you_figure: figures[:you], npc_figure: figures[:npc], hold_at: hold_at, menu: menu
        }.compact) do
          tag.span(speaker, class: "scene__line-speaker") + tag.div(content, class: "scene__line-body")
        end
      end
    end

    # A choice with a menu name is offered after the line carrying that name; one without closes the scene.
    # `submit` names a form the scene submits once it ends after this pick.
    class ChoiceComponent < BaseComponent
      attr_reader :menu

      def initialize(say:, reply: nil, field: nil, value: nil, menu: nil, submit: nil, after: nil,
                     say_figures: {}, reply_figures: {})
        @say = say
        @reply = reply
        @field = field
        @value = value
        @menu = menu
        @submit = submit
        @after = after
        @say_figures = say_figures
        @reply_figures = reply_figures
      end

      def call
        tag.button(@say, type: :button, class: "choice", role: "menuitem", tabindex: -1,
                   data: { scene_target: "choice",
                           action: "click->scene#pick keydown->scene#navigate",
                           say: @say, reply: @reply, field: @field, value: @value, submit: @submit,
                           after: @after,
                           say_you_figure: @say_figures[:you], say_npc_figure: @say_figures[:npc],
                           reply_you_figure: @reply_figures[:you], reply_npc_figure: @reply_figures[:npc] }.compact)
      end
    end

    def initialize(npc:, you:, background_url: nil, open: false, repeat: false, focus: nil, figure: nil, npc_figure: nil, fade_in: false,
                   ambience: nil, bubble: false, submit: nil, persist_backdrop: false)
      @background_url = background_url
      # Keeps a video backdrop playing when Turbo swaps the scene for the next one.
      @persist_backdrop = persist_backdrop
      @bubble = bubble
      # Names a form the scene submits once its last line is read, when no choice named one.
      @submit = submit
      @focus = focus.to_s if FOCUS.include?(focus.to_s)
      # Key of the figure shown until a line names another; see `data-scene-target="figure"`.
      @figure_key = figure
      @npc_figure_key = npc_figure
      @fade_in = fade_in && !open
      @ambience = ambience
      @npc = npc
      @you = you
      @repeat = repeat
      @open = open
    end

    def play(scene, **bindings)
      scene.lines(**bindings).each_with_index do |line, index|
        choices = line.choices
        menu = "line-#{index}" if choices.any?
        with_line(speaker: line.name, side: line.side, voice: line.speaker.voice,
                  character: (line.speaker.name if line.name != line.speaker.name),
                  background_url: line.background_url, focus: line.focus,
                  figures: { you: line.figure_for(:you), npc: line.figure_for(:npc) },
                  hold_at: line.hold_at, menu: menu) { line.text }
        choices.each { |choice| offer(choice, menu: menu) }
      end

      scene.choices(**bindings).each { |choice| offer(choice) }
    end

    private

    def offer(choice, menu: nil)
      with_choice(say: choice.say, reply: choice.reply, field: choice.field, value: choice.value, menu: menu,
                  submit: choice.submit, after: choice.after,
                  say_figures: { you: choice.say_figure_for(:you), npc: choice.say_figure_for(:npc) },
                  reply_figures: { you: choice.reply_figure_for(:you), npc: choice.reply_figure_for(:npc) })
    end

    def menus = choices.group_by(&:menu)

    attr_reader :background_url, :npc, :you, :open, :focus, :figure_key, :fade_in, :ambience

    def video_backdrop? = background_url&.end_with?(".mp4")

    def backdrop_poster = background_url.delete_suffix(".mp4") + ".webp"

    # Firefox builds without a full H.264 decoder (Fedora's) can only play the VP9 copy.
    # A <source> list fell back to the mp4 after a Turbo visit, so the webm goes in src.
    def backdrop_webm
      url = background_url.delete_suffix(".mp4") + ".webm"
      url if Rails.public_path.join(url.delete_prefix("/")).exist?
    end

    def wrapper_attrs
      { class: class_names("scene", "scene--film": video_backdrop?, "scene--bubble": @bubble),
        data: { controller: "scene", scene_open_value: open, scene_repeat_value: @repeat,
                scene_fade_in_value: fade_in, scene_ambience_value: ambience, scene_submit_value: @submit,
                focus: focus, figure: figure_key, npc_figure: @npc_figure_key,
                scene_you_value: you.name, scene_npc_value: npc.name,
                scene_you_voice_value: you.voice, scene_npc_voice_value: npc.voice,
                action: "click->scene#advance" } }
    end

    def first_speaker = lines.first&.speaker

    def panel? = prompt? || alert? || aside?
  end
end
