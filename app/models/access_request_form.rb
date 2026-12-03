# The public request-access form: the sign-in lookup's address check plus an optional note.
class AccessRequestForm < EmailLookup
  include ActiveModel::Attributes::Normalization

  NOTE_MAX_LENGTH = 500

  attribute :note, :string

  # Browsers submit a line break as CRLF but count it as one character toward maxlength.
  normalizes :note, with: ->(note) { note.gsub("\r\n", "\n") }

  validates :note, length: { maximum: NOTE_MAX_LENGTH, message: ->(_object, _data) { I18n.t("access_requests.create.note_too_long") } }
end
