class AccessRequestMailer < ApplicationMailer
  def digest(operator, count)
    @count = count
    @console_url = operations_access_requests_url

    mail(to: operator.email_address, subject: t("access_request_mailer.digest.subject", count: count))
  end
end
