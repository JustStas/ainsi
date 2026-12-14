# frozen_string_literal: true

# Fastlane's Spaceship client gives us the exact external state, including after
# a restart. An accepted upload or beta review submission is not a release.
class TestFlight
  BUNDLE = 'local.ration.Ritm'
  GROUP = 'Ainsi Beta'
  LOCALE = 'en-GB'
  INCLUDES = 'app,preReleaseVersion,buildBetaDetail'
  PENDING = %w[PROCESSING IN_EXPORT_COMPLIANCE_REVIEW].freeze
  ELIGIBLE = %w[READY_FOR_BETA_SUBMISSION WAITING_FOR_BETA_REVIEW IN_BETA_REVIEW
                BETA_APPROVED READY_FOR_BETA_TESTING IN_BETA_TESTING].freeze

  def initialize(app:, group_id:, version:, api:)
    @app, @version, @api = app, version, api
    raise "Expected #{BUNDLE}" unless app.bundle_id == BUNDLE
    @group = app.get_beta_groups.find { |g| g.id == group_id && g.name == GROUP && g.is_internal_group == false }
    raise "Expected the external #{GROUP} group" unless @group
  end

  # New uploads can spend several minutes in buildUploads before appearing in builds.
  def next_number
    used = uploads.map(&:cf_build_version) + @api::Build.all(**query).map(&:version)
    raise 'Expected numeric iOS build numbers' unless used.all? { |n| n.to_s.match?(/\A\d+\z/) }
    (used.map(&:to_i).max || 0) + 1
  end

  def status(number)
    build = find_build(number)
    state = build ? external_state(build) : upload_state(number)
    member = build && assigned?(build)
    puts "Ainsi #{@version} (#{number})  #{state}  #{GROUP}: #{member ? 'assigned' : 'not assigned'}"
    return false unless state == 'IN_BETA_TESTING' && member

    puts "Testing · #{GROUP}"
    puts @group.public_link if @group.public_link_enabled
    true
  end

  def distribute(number, notes, timeout: 7_200, interval: 25)
    raise 'What to Test must contain 1–4000 bytes' if notes.strip.empty? || notes.bytesize > 4000
    deadline = monotonic + timeout
    submitted = assigned = prepared = false
    last = nil
    loop do
      build = find_build(number)
      state = build ? external_state(build) : upload_state(number)
      puts "Ainsi #{@version} (#{number})  #{state}" if state != last
      last = state
      if build && ELIGIBLE.include?(state)
        member = assigned?(build)
        return true if member && state == 'IN_BETA_TESTING'

        if !prepared && %w[READY_FOR_BETA_SUBMISSION BETA_APPROVED READY_FOR_BETA_TESTING].include?(state)
          prepare(build, notes)
          prepared = true
        end
        if state == 'READY_FOR_BETA_SUBMISSION' && !submitted
          build.post_beta_app_review_submission
          submitted = true
          puts 'Submitted for TestFlight Beta App Review.'
        end
        unless member || assigned
          build.add_beta_groups(beta_groups: [@group])
          assigned = true
          puts "Requested access for #{GROUP}."
        end
      elsif !PENDING.include?(state) && state != 'NOT_FOUND'
        raise "Apple reported #{state}. Check this build in App Store Connect."
      end
      remaining = deadline - monotonic
      raise "Still waiting for #{GROUP} (#{state}). Run make beta-resume." if remaining <= 0
      sleep [interval, remaining].min
    end
  end

  private

  def monotonic
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  def query
    { app_id: @app.id, version: @version, platform: 'IOS', includes: INCLUDES }
  end

  def uploads
    filter = { platform: 'IOS', cfBundleShortVersionString: @version }
    @api.get_build_uploads(app_id: @app.id, filter: filter, limit: 200).all_pages.flat_map(&:to_models)
  end

  def upload_state(number)
    upload = uploads.find { |u| u.cf_build_version == number.to_s }
    return 'NOT_FOUND' unless upload

    state = upload.state.fetch('state')
    %w[AWAITING_UPLOAD PROCESSING COMPLETE].include?(state) ? 'PROCESSING' : state
  end

  def find_build(number)
    builds = @api::Build.all(**query, build_number: number.to_s)
    return if builds.empty?

    b = builds.first
    unless builds.one? && b.app_id == @app.id && b.bundle_id == BUNDLE && b.platform == 'IOS' &&
           b.app_version == @version && b.version == number.to_s
      raise "Unexpected build returned for #{@version} (#{number})"
    end
    b
  end

  def external_state(build)
    return 'EXPIRED' if build.expired
    return build.processing_state unless build.processing_state == 'VALID'

    build.build_beta_detail&.external_build_state || 'PROCESSING'
  end

  def assigned?(build)
    @group.fetch_builds.any? { |other| other.id == build.id }
  end

  def prepare(build, notes)
    info = build.get_beta_build_localizations.find { |l| l.locale == LOCALE }
    if !info
      @api.post_beta_build_localizations(build_id: build.id, attributes: { locale: LOCALE, whatsNew: notes })
    elsif info.whats_new != notes
      @api.patch_beta_build_localizations(localization_id: info.id, attributes: { whatsNew: notes })
    end
    detail = build.build_beta_detail
    return if detail.auto_notify_enabled

    @api.patch_build_beta_details(build_beta_details_id: detail.id, attributes: { autoNotifyEnabled: true })
  end
end
