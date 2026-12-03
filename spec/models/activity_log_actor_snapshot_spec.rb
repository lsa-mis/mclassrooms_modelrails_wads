require "rails_helper"

# An audit row outlives its actor: a name snapshot replaces the actor_id FK (#1122).
RSpec.describe "ActivityLog actor snapshot" do
  def dana
    create(:user, first_name: "Dana", last_name: "Ruiz")
  end

  def rename_own_workspace(actor)
    workspace = actor.workspaces.sole
    acting_as(actor, workspace: workspace) { workspace.update!(name: "Renamed") }
    workspace.activities.last
  end

  def write_row(actor:, workspace:, **attributes)
    ActivityLog.create!(action: "workspace.updated", trackable: workspace,
                        actor: actor, workspace: workspace, **attributes)
  end

  # Raw SQL: readonly? refuses update_columns; only a legacy row is blank.
  def blank_the_snapshot(log)
    ActiveRecord::Base.connection.execute(
      "UPDATE activity_logs SET actor_name = NULL WHERE id = #{log.id}"
    )
  end

  describe "at write time" do
    it "records the actor's name on the row" do
      actor = dana

      log = rename_own_workspace(actor)

      expect(log.actor_name).to eq("Dana Ruiz")
    end

    # Derived, never caller-supplied (#1250).
    it "refuses a snapshot supplied by the caller" do
      actor = dana
      workspace = actor.workspaces.sole

      log = write_row(actor: actor, workspace: workspace, actor_name: "Someone Else")

      expect(log.reload.actor_name).to eq("Dana Ruiz")
    end

    # "" used to slip past a `.nil?` guard and read back as departed.
    it "overwrites an empty snapshot rather than reading it back as departed" do
      actor = dana
      workspace = actor.workspaces.sole

      log = write_row(actor: actor, workspace: workspace, actor_name: "")

      expect(log.reload.display_subject).to eq("Dana Ruiz")
    end

    it "leaves the snapshot blank when there is no actor" do
      workspace = dana.workspaces.sole

      log = write_row(actor: nil, workspace: workspace)

      expect(log.actor_name).to be_nil
    end

    it "does not follow the actor's later rename" do
      actor = dana
      log = rename_own_workspace(actor)

      actor.update!(first_name: "Dee", last_name: "Ruiz")

      expect(log.reload.display_subject).to eq("Dana Ruiz")
    end
  end

  describe "after the actor is gone" do
    # Only that this table stopped blocking deletion; five other FKs still do (#1248).
    it "stops being a reason the actor cannot be destroyed" do
      actor = dana
      rename_own_workspace(actor)
      expect(ActivityLog.where(actor_id: actor.id)).to be_any

      expect { actor.destroy! }.not_to raise_error
    end

    it "still names who acted" do
      actor = dana
      log = rename_own_workspace(actor)

      actor.destroy!

      expect(log.reload.display_subject).to eq("Dana Ruiz")
    end

    # A person did this, so a departed actor is never "System".
    it "distinguishes a departed actor from no actor at all" do
      actor = dana
      orphan = write_row(actor: actor, workspace: actor.workspaces.sole)
      blank_the_snapshot(orphan)

      actor.destroy!

      expect(orphan.reload.display_subject).to eq(I18n.t("activity.departed_actor"))
    end

    # A pre-snapshot row with a living actor resolves live, so it follows a rename.
    it "resolves a pre-snapshot row through its living actor" do
      actor = dana
      log = write_row(actor: actor, workspace: actor.workspaces.sole)
      blank_the_snapshot(log)

      expect(log.reload.display_subject).to eq("Dana Ruiz")

      actor.update!(first_name: "Dee")
      expect(log.reload.display_subject).to eq("Dee Ruiz")
    end

    it "reports no subject at all when the row never had an actor" do
      workspace = dana.workspaces.sole

      log = write_row(actor: nil, workspace: workspace)

      expect(log.display_subject).to be_nil
    end
  end

  # Both columns fail the same way (#1122).
  it "keeps actor_id and trackable_id consistently free of foreign keys" do
    fks = ActiveRecord::Base.connection.foreign_keys("activity_logs").map(&:column)

    # POSITIVE CONTROL: absences also pass on an empty list.
    expect(fks).to include("workspace_id"),
      "the foreign-key reader returned nothing useful, so the two absences below prove nothing"

    expect(fks).not_to include("actor_id"),
      "actor_id regained a FK, so a departed actor blocks user deletion again (#1122)"
    expect(fks).not_to include("trackable_id"),
      "trackable_id is polymorphic and cannot carry a FK"
  end
end
