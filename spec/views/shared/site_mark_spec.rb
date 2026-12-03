require "rails_helper"

# A fork replaces the brand mark partial wholesale, so its contract with the
# template's lockup is asserted here (#1104).
RSpec.describe "shared/_site_mark.html.erb", type: :view do
  def render_mark_roots
    render partial: "shared/site_mark"
    Nokogiri::HTML5.fragment(rendered).children.reject { |node| node.text? && node.text.strip.empty? }
  end

  it "is exactly one <svg> and nothing else — the lockup owns layout, the mark owns paint" do
    roots = render_mark_roots

    expect(roots.map(&:name)).to eq([ "svg" ])
  end

  it "is decorative: the brand name next to it is what assistive tech reads" do
    svg = render_mark_roots.first

    expect(svg["aria-hidden"]).to eq("true")
  end

  it "inherits its color, so text-interactive re-lights it under .dark" do
    svg = render_mark_roots.first

    expect(svg["fill"]).to eq("currentColor")
  end

  it "carries a viewBox and no width, height, or class, so the caller can size it" do
    svg = render_mark_roots.first

    expect(svg["viewBox"]).to be_present
    expect(svg.attributes.keys).not_to include("width", "height", "class")
  end
end
