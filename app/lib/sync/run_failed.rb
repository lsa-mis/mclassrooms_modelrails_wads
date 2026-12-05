module Sync
  class RunFailed < StandardError
    def self.report(run, cause: nil)
      phases = run.sync_phases.failed.order(:id)
      keys = phases.map(&:key)
      detail = cause ? "#{cause.class}: #{cause.message}" : phases.flat_map(&:error_messages).first
      Rails.error.report(
        new("Sync run #{run.id} failed#{" at #{keys.to_sentence}" if keys.any?}#{": #{detail}" if detail}"),
        handled: true, severity: :error, source: "sync",
        context: { sync_run_id: run.id, workspace: run.workspace&.slug, failed_phases: keys, dry_run: run.dry_run? }
      )
    end
  end
end
