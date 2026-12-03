require "rails_helper"

RSpec.describe AvatarHelper, type: :helper do
  def jane(**columns)
    create(:user, first_name: "Jane", last_name: "Doe").tap do |user|
      user.update_columns(columns) if columns.any?
    end
  end

  def jane_with_upload(**columns)
    user = jane
    user.avatar.attach(
      io: File.open(Rails.root.join("spec/fixtures/files/avatar.png")),
      filename: "avatar.png",
      content_type: "image/png"
    )
    user.update_columns(avatar_source: "upload", **columns)
    user
  end

  describe "#avatar_for" do
    context "with upload source" do
      it "renders an image tag with Active Storage variant" do
        user = jane_with_upload

        result = helper.avatar_for(user, size: :md)

        expect(result).to have_css("img.rounded-full.object-cover")
      end

      it "renders correct size classes" do
        user = jane_with_upload

        result = helper.avatar_for(user, size: :lg)

        expect(result).to have_css("img.w-16.h-16")
      end

      it "renders aria-hidden by default" do
        user = jane_with_upload

        result = helper.avatar_for(user, size: :md)

        expect(result).to have_css("img[aria-hidden='true']")
      end

      it "renders role=img with aria_label when provided" do
        user = jane_with_upload

        result = helper.avatar_for(user, size: :md, aria_label: "Jane Doe")

        expect(result).to have_css("img[role='img'][aria-label='Jane Doe']")
        expect(result).not_to have_css("img[aria-hidden]")
      end

      # #756: the recovery pair the component already gives workspace/project
      # logos — a 404ing avatar swaps to initials instead of the broken-image glyph.
      it "arms broken-image recovery with hidden initials fallback" do
        user = jane_with_upload

        result = helper.avatar_for(user, size: :md)

        expect(result).to have_css("[data-controller='avatar'] img[data-action='error->avatar#showFallback']")
        expect(result).to have_css(
          "[data-controller='avatar'] span[data-avatar-target='fallback'].bg-interactive",
          text: "JD", visible: :hidden
        )
      end

      it "keeps a custom hue on the recovery initials" do
        user = jane_with_upload(primary_color: 270)

        result = helper.avatar_for(user, size: :md)

        expect(result).to have_css(
          "span[data-avatar-target='fallback'].bg-hue-initials[style='--hue: 270']",
          visible: :hidden
        )
      end
    end

    context "with gravatar source" do
      def jane_with_gravatar
        jane(avatar_source: "gravatar", has_gravatar: true)
      end

      it "renders an image tag with Gravatar URL" do
        user = jane_with_gravatar

        result = helper.avatar_for(user, size: :md)

        hash = Digest::SHA256.hexdigest(user.email_address.strip.downcase)
        expect(result).to have_css("img[src*='gravatar.com/avatar/#{hash}']")
      end

      it "passes correct pixel size to Gravatar URL" do
        user = jane_with_gravatar

        result = helper.avatar_for(user, size: :lg)

        expect(result).to have_css("img[src*='s=64']")
      end

      it "renders aria-hidden by default" do
        user = jane_with_gravatar

        result = helper.avatar_for(user, size: :md)

        expect(result).to have_css("img[aria-hidden='true']")
      end

      it "does not include an inline onerror handler (CSP compliance)" do
        user = jane_with_gravatar

        result = helper.avatar_for(user, size: :md)

        expect(result).not_to have_css("img[onerror]")
      end

      it "includes loading=lazy for performance" do
        user = jane_with_gravatar

        result = helper.avatar_for(user, size: :md)

        expect(result).to have_css("img[loading='lazy']")
      end

      it "arms broken-image recovery with hidden initials fallback (#756)" do
        user = jane_with_gravatar

        result = helper.avatar_for(user, size: :md)

        expect(result).to have_css("[data-controller='avatar'] img[data-action='error->avatar#showFallback']")
        expect(result).to have_css(
          "[data-controller='avatar'] span[data-avatar-target='fallback']",
          text: "JD", visible: :hidden
        )
      end
    end

    context "with initials source" do
      def jane_with_initials(**columns)
        jane(avatar_source: "initials", **columns)
      end

      it "renders a span with initials text" do
        user = jane_with_initials

        result = helper.avatar_for(user, size: :md)

        expect(result).to have_css("span", text: "JD")
      end

      it "renders correct Tailwind classes" do
        user = jane_with_initials

        result = helper.avatar_for(user, size: :md)

        expect(result).to have_css("span.rounded-full.bg-interactive.text-text-on-interactive")
      end

      it "renders correct size classes" do
        user = jane_with_initials

        result = helper.avatar_for(user, size: :sm)

        expect(result).to have_css("span.w-8.h-8")
      end

      it "renders aria-hidden by default" do
        user = jane_with_initials

        result = helper.avatar_for(user, size: :md)

        expect(result).to have_css("span[aria-hidden='true']")
      end

      it "renders role=img with aria_label when provided" do
        user = jane_with_initials

        result = helper.avatar_for(user, size: :md, aria_label: "Jane Doe")

        expect(result).to have_css("span[role='img'][aria-label='Jane Doe']")
      end

      context "with custom primary_color" do
        it "renders CSS custom property --hue and bg-hue-initials class" do
          user = jane_with_initials(primary_color: 270)

          result = helper.avatar_for(user, size: :md)

          expect(result).to have_css("span.bg-hue-initials[style*='--hue: 270']")
        end

        it "does not include bg-interactive class" do
          user = jane_with_initials(primary_color: 270)

          result = helper.avatar_for(user, size: :md)

          expect(result).not_to have_css("span.bg-interactive")
        end
      end

      context "with the default primary_color" do
        it "uses bg-interactive class" do
          user = jane_with_initials(primary_color: Identity::DEFAULT_HUE)

          result = helper.avatar_for(user, size: :md)

          expect(result).to have_css("span.bg-interactive")
        end

        it "does not include inline style" do
          user = jane_with_initials(primary_color: Identity::DEFAULT_HUE)

          result = helper.avatar_for(user, size: :md)

          expect(result).not_to have_css("span[style]")
        end
      end
    end

    context "sizes" do
      def rendered_initials(size:)
        helper.avatar_for(jane(avatar_source: "initials"), size: size)
      end

      it "renders xs size" do
        result = rendered_initials(size: :xs)

        expect(result).to have_css("span.w-6.h-6")
      end

      it "renders sm size" do
        result = rendered_initials(size: :sm)

        expect(result).to have_css("span.w-8.h-8")
      end

      it "renders md size" do
        result = rendered_initials(size: :md)

        expect(result).to have_css("span.w-10.h-10")
      end

      it "renders lg size" do
        result = rendered_initials(size: :lg)

        expect(result).to have_css("span.w-16.h-16")
      end

      it "renders xl size" do
        result = rendered_initials(size: :xl)

        expect(result).to have_css("span.w-32.h-32")
      end
    end

    context "edge cases" do
      it "falls back to initials when source is upload but avatar was purged" do
        user = jane(avatar_source: "upload")

        result = helper.avatar_for(user, size: :md)

        expect(result).to have_css("span", text: "JD")
      end

      it "falls back to initials when source is gravatar but email is blank" do
        user = jane(avatar_source: "gravatar", has_gravatar: true)
        allow(user).to receive(:email_address).and_return(nil)

        result = helper.avatar_for(user, size: :md)

        expect(result).to have_css("span", text: "JD")
      end

      # A stale gravatar source must not render an image that 404s;
      # Identity#gravatar_url is consistency-gated.
      it "falls back to initials when gravatar is no longer an available source" do
        user = jane(avatar_source: "gravatar", has_gravatar: false)

        result = helper.avatar_for(user, size: :md)

        expect(result).to have_css("span", text: "JD")
        expect(result).not_to have_css("img")
      end
    end
  end
end
