require "rails_helper"

RSpec.describe InvitationBlock, type: :model do
  describe "validations" do
    it "requires a well-formed email" do
      inviter = create(:user)

      expect(build(:invitation_block, inviter: inviter, email: "not-an-email")).not_to be_valid
      expect(build(:invitation_block, inviter: inviter, email: "")).not_to be_valid
      expect(build(:invitation_block, inviter: inviter, email: "ok@example.com")).to be_valid
    end

    it "enforces uniqueness per inviter at the validation layer too" do
      inviter = create(:user)
      create(:invitation_block, inviter: inviter, email: "dup@example.com")

      expect(build(:invitation_block, inviter: inviter, email: "dup@example.com")).not_to be_valid
      expect(build(:invitation_block, inviter: create(:user), email: "dup@example.com")).to be_valid
    end
  end

  describe "encryption (T2)" do
    it "stores ciphertext, not the address" do
      block = create(:invitation_block, email: "secret@example.com")

      raw = ActiveRecord::Base.connection.select_value(
        "SELECT email FROM invitation_blocks WHERE id = #{block.id}"
      )

      expect(raw).not_to include("secret@example.com")
      expect(InvitationBlock.find_by(email: "secret@example.com")).to eq(block)
    end

    it "downcases at the cipher on a write that skips the normalizes decoration" do
      # The bare type shares the column's scheme but not `normalizes`, so this
      # proves `downcase:` is a cipher-level guarantee.
      block = create(:invitation_block, email: "placeholder@example.com")
      bare_type = ActiveRecord::Encryption::EncryptedAttributeType.new(
        scheme: InvitationBlock.type_for_attribute(:email).scheme
      )
      ciphertext = bare_type.serialize("MiXeD@Example.COM")

      ActiveRecord::Base.connection.execute(
        "UPDATE invitation_blocks SET email = #{ActiveRecord::Base.connection.quote(ciphertext)} WHERE id = #{block.id}"
      )

      expect(InvitationBlock.find_by(email: "mixed@example.com")).to be_present
    end
  end

  describe "normalization (Ruling T1-1)" do
    it "strips surrounding whitespace before validation and encryption" do
      # Only `normalizes` strips (app/lib/email_normalizer.rb); without it this
      # padded input fails User::EMAIL_FORMAT.
      block = create(:invitation_block, email: "  Pad@Example.COM  ")

      expect(InvitationBlock.find_by(email: "pad@example.com")).to eq(block)
    end
  end

  describe "creation writes no activity rows (T27, model half)" do
    it "leaves the ActivityLog table untouched" do
      # Created outside the block: user onboarding writes activity rows of its own.
      inviter = create(:user)

      expect { create(:invitation_block, inviter: inviter, email: "quiet@example.com") }
        .not_to change(ActivityLog, :count)
    end
  end

  describe ".block! (T3, T4, T5, T6)" do
    def workspace_invitation(inviter)
      create(:invitation, invitable: create(:workspace), invited_by: inviter)
    end

    # A rival commits the same block right after this caller's lookup misses.
    def insert_rival_block(inviter, email)
      described_class.insert_all!([ { inviter_id: inviter.id, email: email,
                                      created_at: 1.day.ago, updated_at: 1.day.ago } ])
    end

    def with_rival_block_after_query(inviter, email, query_name)
      raced = false
      commit_rival = lambda do |*, payload|
        next if raced || payload[:name] != query_name

        raced = true
        insert_rival_block(inviter, email)
      end

      ActiveSupport::Notifications.subscribed(commit_rival, "sql.active_record") { yield }
    end

    # The rival lands after validation passed, so the unique index refuses the insert and the savepoint rolls
    # the rival row back with it; one test connection cannot commit it separately, so it is written again.
    def with_index_race(inviter, email)
      phase = :waiting
      race = lambda do |*, payload|
        if phase == :waiting && payload[:name] == "InvitationBlock Pluck"
          phase = :collided
          insert_rival_block(inviter, email)
        elsif phase == :collided && payload[:sql].to_s.start_with?("ROLLBACK TO SAVEPOINT")
          phase = :committed
          insert_rival_block(inviter, email)
        end
      end

      ActiveSupport::Notifications.subscribed(race, "sql.active_record") { yield }
    end

    it "is idempotent under a double submit" do
      inviter = create(:user)
      invitation = workspace_invitation(inviter)

      expect {
        2.times { described_class.block!(inviter: inviter, email: invitation.email) }
      }.to change(described_class, :count).by(1)
    end

    # The loser of the race sees RecordInvalid when validation reads the winner's row.
    it "absorbs a uniqueness race the validation catches (T3)" do
      inviter = create(:user)

      block = with_rival_block_after_query(inviter, "raced@example.com", "InvitationBlock Load") do
        described_class.block!(inviter: inviter, email: "raced@example.com")
      end

      expect(block).to eq(described_class.find_by(inviter: inviter, email: "raced@example.com"))
      # The rival's backdated row: proves the race fired rather than a plain create.
      expect(block.created_at).to be < 1.hour.ago
    end

    # Rails' create_or_find_by! absorbs an index collision, so the model has no arm for it.
    it "absorbs a uniqueness race the index catches (T3)" do
      inviter = create(:user)

      block = with_index_race(inviter, "raced@example.com") do
        described_class.block!(inviter: inviter, email: "raced@example.com")
      end

      expect(block.created_at).to be < 1.hour.ago
      expect(described_class.where(inviter: inviter).count).to eq(1)
    end

    it "retroactively stamps this inviter's pending invitations to the address, and only theirs (T4)" do
      inviter = create(:user)

      travel_to(Time.zone.local(2026, 9, 1, 12)) do
        other_invitable = create(:invitation, email: "target@example.com",
                                 invitable: create(:workspace), invited_by: inviter)
        same = create(:invitation, email: "target@example.com",
                      invitable: create(:workspace), invited_by: inviter)
        strangers = create(:invitation, email: "target@example.com",
                           invitable: create(:workspace), invited_by: create(:user))

        described_class.block!(inviter: inviter, email: "target@example.com")

        expect(Invitation.find(same.id)).to be_suppressed
        expect(Invitation.find(other_invitable.id)).to be_suppressed
        expect(Invitation.find(strangers.id)).not_to be_suppressed
      end
    end

    it "skips a colliding stamp and continues to later rows (T4)" do
      inviter = create(:user)
      workspace = create(:workspace)
      live = create(:invitation, email: "collide@example.com",
                    invitable: workspace, invited_by: inviter)
      # The ghost holds the (email, invitable, inviter) ghost slot, so stamping
      # `live` collides; pending_live/pending_ghosts admit only this order.
      create(:invitation, :suppressed, suppressed_at: 1.hour.ago, email: "collide@example.com",
             invitable: workspace, invited_by: inviter)
      later = create(:invitation, email: "collide@example.com",
                     invitable: create(:workspace), invited_by: inviter)

      expect { described_class.block!(inviter: inviter, email: "collide@example.com") }
        .not_to raise_error

      expect(Invitation.find(live.id)).not_to be_suppressed   # ghost holds the slot
      expect(Invitation.find(later.id)).to be_suppressed      # loop continued
    end

    it "sweeps only the invitee's notification rows for this inviter's invitations (T5)" do
      inviter = create(:user)
      invitation = workspace_invitation(inviter)
      invitee = create(:user, email_address: invitation.email)
      WorkspaceInvitationExpiringSoonNotifier.with(record: invitation).deliver(invitee)
      # Two survivors: another address's row, and the inviter's own row about THIS
      # invitation, whose deletion would be the tell (invariant I1).
      other_address = workspace_invitation(inviter)
      WorkspaceInvitationExpiringSoonNotifier.with(record: other_address).deliver(invitee)
      WorkspaceInvitationResentNotifier.with(record: invitation).deliver(inviter)

      expect { described_class.block!(inviter: inviter, email: invitation.email) }
        .to change { invitee.notifications.count }.by(-1)

      expect(inviter.notifications.count).to be >= 1   # inviter's rows survive
    end

    it "works for an address with no account (T6)" do
      inviter = create(:user)
      create(:invitation, email: "noaccount@example.com", invitable: create(:workspace), invited_by: inviter)

      expect { described_class.block!(inviter: inviter, email: "noaccount@example.com") }
        .to change(described_class, :count).by(1)
    end
  end

  # Unblocking clears the stamp too, in one transaction, or bulk_invite! duplicates (#812).
  describe ".unblock!" do
    def invitation_to(email, inviter)
      create(:invitation, email: email, invitable: create(:workspace), invited_by: inviter)
    end

    it "removes the block and clears the stamps this inviter set on that address" do
      inviter = create(:user)
      invitation = invitation_to("undo@example.com", inviter)
      described_class.block!(inviter: inviter, email: "undo@example.com")
      expect(invitation.reload.suppressed_at).to be_present

      expect { described_class.unblock!(inviter: inviter, email: "undo@example.com") }
        .to change(described_class, :count).by(-1)

      expect(invitation.reload.suppressed_at).to be_nil
    end

    # A stamp can outlive its block, so the method must not need to find one.
    it "clears a stamp whose block row is already gone" do
      inviter = create(:user)
      invitation = invitation_to("orphan@example.com", inviter)
      described_class.block!(inviter: inviter, email: "orphan@example.com")
      described_class.where(inviter: inviter, email: "orphan@example.com").delete_all

      described_class.unblock!(inviter: inviter, email: "orphan@example.com")

      expect(invitation.reload.suppressed_at).to be_nil
    end

    it "leaves another inviter's block and stamps alone" do
      inviter = create(:user)
      other_inviter = create(:user)
      mine = invitation_to("shared@example.com", inviter)
      theirs = invitation_to("shared@example.com", other_inviter)
      described_class.block!(inviter: inviter, email: "shared@example.com")
      described_class.block!(inviter: other_inviter, email: "shared@example.com")

      described_class.unblock!(inviter: inviter, email: "shared@example.com")

      expect(mine.reload.suppressed_at).to be_nil
      expect(theirs.reload.suppressed_at).to be_present
      expect(described_class.exists?(inviter: other_inviter, email: "shared@example.com")).to be(true)
    end

    it "is idempotent when there is nothing to undo" do
      inviter = create(:user)

      expect { described_class.unblock!(inviter: inviter, email: "never@example.com") }
        .not_to change(described_class, :count)
    end

    # Callback-free, like the stamping writes (security.md invariant I4).
    it "writes no activity rows" do
      inviter = create(:user)
      invitation_to("quiet@example.com", inviter)
      described_class.block!(inviter: inviter, email: "quiet@example.com")

      expect { described_class.unblock!(inviter: inviter, email: "quiet@example.com") }
        .not_to change(ActivityLog, :count)
    end
  end
end
