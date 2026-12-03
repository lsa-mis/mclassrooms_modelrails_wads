require "rails_helper"
require "nokogiri"

RSpec.describe "The how-code-ships guide" do
  def shipping_guide_source = guide_page_source("developer/how-code-ships")

  def shipping_guide_rendered = Nokogiri::HTML5.fragment(Markdowndocs::MarkdownRenderer.render(shipping_guide_source.sub(/\A---\n.*?\n---\n/m, "")))

  def shipping_guide_steps = shipping_guide_rendered.css("ol.walkthrough > li[id^='step-']")

  it "walks a PR through twelve numbered steps, in order, after the renderer has sanitized them" do
    steps = shipping_guide_steps

    expect(steps.map { |step| step["id"] }).to eq((1..12).map { |n| "step-#{n}" })
    steps.each { |step| expect(step.at_css("h3")&.text).to be_present }
  end

  it "gives every step a closed drawer of commands, and says when to move on outside it" do
    steps = shipping_guide_steps

    steps.each do |step|
      drawer = step.at_css("details")

      expect(drawer).to be_present, "#{step['id']} has no drawer"
      expect(drawer["open"]).to be_nil
      expect(drawer.at_css("summary").text.strip).to eq("Commands")
      expect(drawer.css("code")).not_to be_empty
      expect(drawer.text).not_to include("Move on when")
      expect(step.text).to include("Move on when")
    end
  end

  it "shows where a fix's changelog line goes after the release is named, outside the drawer" do
    step = shipping_guide_steps.find { |s| s["id"] == "step-5" }
    step.at_css("details").remove

    expect(step.text).to include("changelog line goes under")
  end

  it "keeps every source line short enough for a file reader to show whole" do
    long = shipping_guide_source.lines.each_with_index.select { |line, _| line.length > 2_000 }.map { |_, i| i + 1 }

    expect(long).to be_empty, "lines over 2,000 characters: #{long.join(', ')}"
  end

  it "tints each step's marker with its area's color" do
    markers = shipping_guide_steps.map { |step| step.at_css(".lane-cell > span[aria-hidden]:not(.absolute.inset-y-0)") }

    expect(markers.map { |m| m["class"][/\bbg-[a-z-]+(?:\/\d+)?/] }).to all(satisfy { |bg| bg && bg != "bg-surface" })
  end

  it "marks each step on its branch's lane, so the git graph survives the sanitizer" do
    shipping_guide_steps.each do |step|
      expect(step.at_css("svg line, svg path")).to be_present, "#{step['id']} lost its lane drawing"
    end
  end

  it "cites only bin/ scripts the template ships" do
    cited = shipping_guide_source.scan(%r{\bbin/[a-z][a-z0-9_-]*}).uniq

    expect(cited).to include("bin/release", "bin/kamal", "bin/dev")
    expect(cited.reject { |script| Rails.root.join(script).exist? }).to be_empty
  end

  it "colors with the semantic token classes only, never a raw color value" do
    expect(shipping_guide_source).not_to match(/(?<![&\w])#\h{3}(?:\h{3})?\b|oklch\(|rgba?\(|hsla?\(|-\[#/)
  end

  it "says a new fork starts with every switch off, and what each switch changes" do
    rendered = shipping_guide_rendered

    expect(rendered.text).to include("A new fork starts with all four off")
    expect(rendered.css("a[href='#when-a-switch-is-off']")).not_to be_empty
    expect(rendered.at_css("#when-a-switch-is-off")).to be_present
    expect(rendered.text).to include("AUTO_RELEASE", "DEPLOY_STAGING", "DEPLOY_PRODUCTION", "bin/branch-rules")
  end

  it "links the urgent-fix route from the top of the page" do
    rendered = shipping_guide_rendered

    expect(rendered.at_css("#urgent-fix")).to be_present
    expect(rendered.css("a[href='#urgent-fix']")).not_to be_empty
  end
end
