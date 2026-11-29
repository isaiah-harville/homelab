version: 1
metadata:
  # Keep this name stable: it is unique-constrained in authentik's database and
  # the ConfigMap it ships in now has a stable name too, so the same
  # BlueprintInstance is updated in place on every change.
  name: Homelab login customization
entries:
  - model: authentik_sources_oauth.oauthsource
    id: github-source
    identifiers:
      slug: github
    attrs:
      name: GitHub
      enabled: true
      promoted: true
      # Sign-in only: no enrollment flow, so GitHub and Google never create
      # accounts. A person an admin created signs in here when the provider's
      # email matches theirs (email_link); anyone else is refused.
      user_matching_mode: email_link
      authentication_flow: !Find [authentik_flows.flow, [slug, default-source-authentication]]
      enrollment_flow: null
      provider_type: github
      authorization_url: https://github.com/login/oauth/authorize
      access_token_url: https://github.com/login/oauth/access_token
      profile_url: https://api.github.com/user
      authorization_code_auth_method: post_body
      consumer_key: !Env [AUTHENTIK_GITHUB_CLIENT_ID, ""]
      consumer_secret: !Env [AUTHENTIK_GITHUB_CLIENT_SECRET, ""]
  - model: authentik_sources_oauth.oauthsource
    id: google-source
    identifiers:
      slug: google
    attrs:
      name: Google
      enabled: true
      promoted: true
      user_matching_mode: email_link
      authentication_flow: !Find [authentik_flows.flow, [slug, default-source-authentication]]
      enrollment_flow: null
      provider_type: google
      authorization_url: https://accounts.google.com/o/oauth2/auth
      access_token_url: https://oauth2.googleapis.com/token
      profile_url: https://www.googleapis.com/oauth2/v1/userinfo
      authorization_code_auth_method: post_body
      consumer_key: !Env [AUTHENTIK_GOOGLE_CLIENT_ID, ""]
      consumer_secret: !Env [AUTHENTIK_GOOGLE_CLIENT_SECRET, ""]
  - model: authentik_flows.flow
    id: recovery-flow
    identifiers:
      slug: default-recovery-flow
    attrs:
      name: Default recovery flow
      title: Reset your password
      designation: recovery
      # Self-service: anyone signed out can ask for a reset link by email. An
      # admin's "Create recovery link" still works and skips the first two steps.
      authentication: require_unauthenticated
  - model: authentik_stages_prompt.prompt
    id: recovery-password
    identifiers:
      name: default-recovery-field-password
    attrs:
      field_key: password
      label: Password
      type: password
      required: true
      placeholder: Password
      order: 0
      placeholder_expression: false
  - model: authentik_stages_prompt.prompt
    id: recovery-password-repeat
    identifiers:
      name: default-recovery-field-password-repeat
    attrs:
      field_key: password_repeat
      label: Password (repeat)
      type: password
      required: true
      placeholder: Password (repeat)
      order: 1
      placeholder_expression: false
  - model: authentik_stages_prompt.promptstage
    id: recovery-password-stage
    identifiers:
      name: Set a local password
    attrs:
      fields:
        - !KeyOf recovery-password
        - !KeyOf recovery-password-repeat
      validation_policies: []
  - model: authentik_flows.flowstagebinding
    identifiers:
      target: !Find [authentik_flows.flow, [slug, default-source-enrollment]]
      stage: !KeyOf recovery-password-stage
      order: -1
    attrs:
      evaluate_on_plan: true
      re_evaluate_policies: false
      policy_engine_mode: any
      invalid_response_action: retry
  - model: authentik_stages_user_write.userwritestage
    id: recovery-user-write
    identifiers:
      name: default-recovery-user-write
    attrs:
      user_creation_mode: never_create
  - model: authentik_stages_user_login.userloginstage
    id: recovery-user-login
    identifiers:
      name: default-recovery-user-login
  # Steps before setting the password, as in authentik's example
  # flows-recovery-email-verification blueprint: identify the account, then
  # email a link. The link resumes the flow after the email step, and the
  # skip-if-restored policy keeps identification from asking again.
  - model: authentik_stages_identification.identificationstage
    id: recovery-identification
    identifiers:
      name: default-recovery-identification
    attrs:
      user_fields:
        - email
        - username
  - model: authentik_stages_email.emailstage
    id: recovery-email
    identifiers:
      name: default-recovery-email
    attrs:
      use_global_settings: true
      token_expiry: minutes=30
      subject: Reset your password
      template: email/password_reset.html
      activate_user_on_success: true
      recovery_max_attempts: 5
      recovery_cache_timeout: minutes=5
  - model: authentik_policies_expression.expressionpolicy
    id: recovery-skip-if-restored
    identifiers:
      name: default-recovery-skip-if-restored
    attrs:
      expression: |
        return bool(request.context.get('is_restored', True))
  - model: authentik_flows.flowstagebinding
    id: recovery-identification-binding
    identifiers:
      target: !KeyOf recovery-flow
      stage: !KeyOf recovery-identification
      order: 1
    attrs:
      evaluate_on_plan: true
      re_evaluate_policies: true
      policy_engine_mode: any
      invalid_response_action: retry
  - model: authentik_policies.policybinding
    identifiers:
      policy: !KeyOf recovery-skip-if-restored
      target: !KeyOf recovery-identification-binding
      order: 0
    attrs:
      negate: false
      enabled: true
      timeout: 30
  - model: authentik_flows.flowstagebinding
    identifiers:
      target: !KeyOf recovery-flow
      stage: !KeyOf recovery-email
      order: 5
    attrs:
      evaluate_on_plan: true
      re_evaluate_policies: true
      policy_engine_mode: any
      invalid_response_action: retry
  - model: authentik_flows.flowstagebinding
    identifiers:
      target: !KeyOf recovery-flow
      stage: !KeyOf recovery-password-stage
      order: 10
    attrs:
      evaluate_on_plan: true
      re_evaluate_policies: false
      policy_engine_mode: any
      invalid_response_action: retry
  - model: authentik_flows.flowstagebinding
    identifiers:
      target: !KeyOf recovery-flow
      stage: !KeyOf recovery-user-write
      order: 20
    attrs:
      evaluate_on_plan: true
      re_evaluate_policies: false
      policy_engine_mode: any
      invalid_response_action: retry
  - model: authentik_flows.flowstagebinding
    identifiers:
      target: !KeyOf recovery-flow
      stage: !KeyOf recovery-user-login
      order: 100
    attrs:
      evaluate_on_plan: true
      re_evaluate_policies: false
      policy_engine_mode: any
      invalid_response_action: retry
  - model: authentik_flows.flow
    identifiers:
      slug: default-authentication-flow
    attrs:
      name: Welcome to Harville Homelab!
      title: Welcome to Harville Homelab!
  - model: authentik_stages_identification.identificationstage
    identifiers:
      name: default-authentication-identification
    attrs:
      sources:
        - !KeyOf github-source
        - !KeyOf google-source
      show_source_labels: true
      # Shows "Forgot password?" under the form.
      recovery_flow: !KeyOf recovery-flow
  - model: authentik_brands.brand
    identifiers:
      domain: authentik-default
    attrs:
      branding_title: Harville Homelab
      branding_logo: homelab-branding/harville-labs-logo.png
      branding_favicon: homelab-branding/harville-labs-favicon.png
      branding_default_flow_background: homelab-branding/homelab-login-background.jpg
      flow_recovery: !KeyOf recovery-flow
# authentik-social-mac: __AUTHENTIK_SOCIAL_SECRET_VERSION__
