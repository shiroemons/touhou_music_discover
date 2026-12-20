# frozen_string_literal: true

module Admin
  class OriginalSongAssignmentsController < BaseController
    helper Admin::OriginalSongAssignmentsHelper

    before_action :authenticate_admin_if_configured

    STATUS_OPTIONS = %w[missing present all].freeze
    VIEW_OPTIONS = %w[albums tracks].freeze
    # 幅 3000px・高さ 1650px の画面で、入力欄の右が下端まで埋まる枚数。
    NEXT_ALBUMS_LIMIT = 48
    # 入力欄の下に次のアルバムを続けるときの、全部を合わせた行数。高さ 1650px の画面に収まり、見出しは 2 行分と数える。
    DESK_ROWS = 30
    ALBUM_HEADING_ROWS = 2
    PASTED_ORIGINAL_SONG_DELIMITER_PATTERN = %r{[,、，/／]+}
    PASTED_ORIGINAL_SONG_LIMIT = 30

    helper_method :album_view?

    def index
      @show_identifiers = show_identifiers?
      return render_album_mode if album_jan_code.present?

      @query = params.fetch(:q, '').to_s.strip
      @status = normalized_status
      @view_mode = normalized_view_mode
      album_view? ? load_albums : load_tracks
    end

    def album
      @status = normalized_status
      return head :not_found unless @status == 'missing'

      tracks = status_scope.where(jan_code: params[:jan_code]).in_album_order
      return head :not_found if tracks.empty?

      render partial: 'admin/original_song_assignments/album_tracks',
             locals: { rows: assignment_rows(tracks), show_identifiers: show_identifiers? }
    end

    # 1 枚ずつの画面で、入力欄の下に続けるアルバム。
    def following
      @show_identifiers = show_identifiers?
      @status = album_mode_status
      jan_codes = Array(params[:jan_codes]).map(&:to_s).first(DESK_ROWS)
      tracks = status_scope.where(jan_code: jan_codes).in_album_order
      @albums = Album.unscoped.where(jan_code: tracks.map(&:jan_code)).in_order_of(:jan_code, jan_codes).to_a
      @rows = assignment_rows(tracks, albums: @albums)
      @missing_track_counts = Track.missing_original_songs.where(jan_code: jan_codes).group(:jan_code).count

      render layout: false
    end

    def update
      errors = update_assignments
      return render_update_errors(errors.join("\n")) if errors.any?
      return redirect_to_next_album if album_jan_code.present? && params[:after_save] == 'next'

      redirect_to assignments_path_after_update, notice: t('admin.original_song_assignments.update_success')
    end

    def options
      render json: { options: original_song_options }
    end

    def resolve
      queries = pasted_original_song_queries
      if queries.size > PASTED_ORIGINAL_SONG_LIMIT
        return render json: { error: t('admin.original_song_assignments.paste_limit', count: PASTED_ORIGINAL_SONG_LIMIT) },
                      status: :unprocessable_content
      end

      render json: { resolutions: pasted_original_song_resolutions(queries) }
    end

    private

    def album_jan_code
      params[:album].to_s
    end

    # 途中まで設定したアルバムに全曲分を貼り直しても行がずれないよう、絞り込みを指定されない限り全曲を出す。
    def render_album_mode
      @album = Album.unscoped.find_by!(jan_code: album_jan_code)
      @status = album_mode_status
      @rows = assignment_rows(status_scope.where(jan_code: @album.jan_code).in_album_order, albums: [@album], image_size: :medium)
      @missing_track_count = missing_track_count(@album.jan_code)

      @remaining_album_count = Admin::OriginalSongQueue.new.albums_count
      @next_albums = Admin::NextAlbum.for(Admin::OriginalSongQueue.ready.after(@album.jan_code).limit(NEXT_ALBUMS_LIMIT))
      @following_jan_codes = following_jan_codes

      render :album_mode
    end

    def album_mode_status
      params[:status] == 'missing' ? 'missing' : 'all'
    end

    # 途中のアルバムを飛ばすと「とばす」「保存して次へ」の順と食い違うため、入りきらなくなった所で止める。
    def following_jan_codes
      rows_count = @rows.records.size
      return [] if rows_count.zero?

      jan_codes = @next_albums.first(DESK_ROWS / ALBUM_HEADING_ROWS).map(&:jan_code)
      track_counts = status_scope.where(jan_code: jan_codes).group(:jan_code).count
      jan_codes.take_while { |jan_code| (rows_count += track_counts.fetch(jan_code) + ALBUM_HEADING_ROWS) <= DESK_ROWS }
    end

    # 画面を読み直すと、正しく付けた分まで入力が消える。画面はそのまま残し、通知だけを足す。
    def render_update_errors(message)
      respond_to do |format|
        format.html { redirect_to assignments_path_after_update, alert: message }
        format.turbo_stream do
          render turbo_stream: turbo_stream.append('admin-toasts', partial: 'admin/shared/toast', locals: { variant: 'error', message: }),
                 status: :unprocessable_content
        end
      end
    end

    def load_albums
      @pagy, @albums = pagy(:offset, assignment_album_scope, limit: Admin::Resource::DEFAULT_ITEMS)
      @catalog = Admin::AlbumCatalog.new(@albums)
      @album_track_counts = status_scope.where(jan_code: @albums.map(&:jan_code)).group(:jan_code).count
      @assignment_track_count = status_scope.where(jan_code: assignment_album_scope.reselect(:jan_code)).count
      # 続きの読み込みでは行しか使わないので、全件のコピー用の文字列は作らない。
      @album_copy_text = album_copy_text unless request.xhr?
    end

    def load_tracks
      @pagy, tracks = pagy(:offset, assignment_scope, limit: Admin::Resource::DEFAULT_ITEMS)
      @rows = assignment_rows(tracks)
    end

    def assignment_rows(tracks, albums: nil, image_size: :small)
      albums ||= Album.unscoped.where(jan_code: tracks.map(&:jan_code).uniq).to_a
      Admin::Rows::AssignmentTracks.new(tracks, albums:, image_size:)
    end

    def album_copy_text
      one_page = @pagy.pages <= 1
      albums = one_page ? @albums : assignment_album_scope.to_a
      catalog = one_page ? @catalog : Admin::AlbumCatalog.new(albums)

      albums.map { |album| [catalog.circle_name(album), album.display_name].join("\t") }.join("\n")
    end

    def assignment_scope
      search_tracks(status_scope).in_album_order
    end

    def status_scope
      filter_by_status(Track.all)
    end

    def search_tracks(scope)
      Admin::SearchQuery.new(@query).narrow(scope) { |narrowed, pattern| Admin::CatalogSearch.tracks(narrowed, pattern) }
    end

    # 検索はアルバムを選ぶ条件にだけ使う。開いた中身まで絞ると、貼り付けた行の配布先が足りなくなる。
    def assignment_album_scope
      scope = Album.unscoped.where(jan_code: status_scope.select(:jan_code))
      scope = scope.where(jan_code: search_tracks(Track.all).select(:jan_code)) if @query.present?

      scope.order(jan_code: :desc)
    end

    def redirect_to_next_album
      jan_code = Admin::OriginalSongQueue.ready.jan_code_after(album_jan_code)
      if jan_code
        return redirect_to(
          admin_track_original_song_assignments_path({ album: jan_code, show_identifiers: ('1' if show_identifiers?) }.compact),
          notice: t('admin.original_song_assignments.update_success')
        )
      end

      # ほかに残っていなくても、今のアルバムに未設定があれば終わっていない。
      count = missing_track_count(album_jan_code)
      return redirect_to(assignments_path_after_update, notice: t('admin.original_song_assignments.last_album_remaining', count:)) if count.positive?

      # 一括取得の実行中は、取り込み中のアルバムが残っていることがある。
      finished = Admin::OriginalSongQueue.new.albums_count.zero?
      redirect_to admin_root_path, notice: t("admin.original_song_assignments.#{finished ? 'all_finished' : 'update_success'}")
    end

    def missing_track_count(jan_code)
      Track.missing_original_songs.where(jan_code:).count
    end

    def filter_by_status(scope)
      case @status
      when 'missing'
        scope.where(id: Track.missing_original_songs.select(:id))
      when 'present'
        scope.where(id: Track.where.associated(:original_songs).distinct.select(:id))
      else
        scope
      end
    end

    def normalized_status
      status = params.fetch(:status, 'missing').to_s
      STATUS_OPTIONS.include?(status) ? status : 'missing'
    end

    def normalized_view_mode
      view = params.fetch(:view, '').to_s
      return 'albums' if @status == 'missing' && (view.blank? || view == 'albums')
      return 'tracks' if VIEW_OPTIONS.include?(view)

      'tracks'
    end

    def album_view?
      @view_mode == 'albums'
    end

    def show_identifiers?
      Array(params.fetch(:show_identifiers, '0')).map(&:to_s).include?('1')
    end

    def update_assignments
      errors = []
      assignments = assignment_params
      return [t('admin.original_song_assignments.no_assignments')] if assignments.empty? || !assignments.values.all? { complete_assignment?(it) }

      Track.transaction do
        # 同時に保存されたときに互いの変更を読み落とさないよう、行を押さえてから今の原曲を読む。
        tracks = Track.where(id: assignments.keys).order(:id).lock.preload(:original_songs).index_by { |track| track.id.to_s }

        assignments.each do |track_id, assignment|
          track = tracks[track_id.to_s]
          if track.blank?
            errors << t('admin.original_song_assignments.track_not_found', id: track_id)
            next
          end

          added_codes, removed_codes = original_song_code_changes(track, assignment)
          next if added_codes.empty? && removed_codes.empty?

          added_songs = OriginalSong.non_duplicated.where(code: added_codes).index_by(&:code)
          missing_codes = added_codes - added_songs.keys
          if missing_codes.any?
            errors << t('admin.original_song_assignments.original_songs_not_found', isrc: track.isrc, codes: missing_codes.join(', '))
            next
          end

          track.original_songs = track.original_songs.reject { |song| song.code.in?(removed_codes) } | added_songs.values_at(*added_codes)
        end

        raise ActiveRecord::Rollback if errors.any?
      end

      errors
    end

    # 保存では表示中の全曲が送られる。送られた内容で丸ごと置き換えると、画面を開いた後に
    # 別の画面や自動紐づけで付いた原曲が消えるため、この画面で足した分と外した分だけを当てる。
    def original_song_code_changes(track, assignment)
      current_codes = track.original_songs.map(&:code)
      loaded_codes = assignment.key?('loaded_codes') ? normalize_original_song_codes(assignment['loaded_codes']) : current_codes
      codes = normalize_original_song_codes(assignment['original_song_codes'])

      [codes - loaded_codes - current_codes, (loaded_codes - codes) & current_codes]
    end

    # 空文字は「全部外す」だが、キーごと欠けた送信まで同じに扱うと、壊れた送信で原曲が消える。
    def complete_assignment?(assignment)
      assignment.is_a?(Hash) && assignment.key?('original_song_codes')
    end

    def assignment_params
      assignments = params.fetch(:assignments, {})
      assignments.respond_to?(:to_unsafe_h) ? assignments.to_unsafe_h : assignments.to_h
    end

    def normalize_original_song_codes(value)
      value.to_s.split(%r{[\s,/]+}).map(&:strip).compact_blank.uniq
    end

    def original_song_options
      original_song_scope.limit(Admin::Resource::FORM_ASSOCIATION_AUTOCOMPLETE_LIMIT).map { |original_song| Admin::OriginalSongOption.for(original_song) }
    end

    def pasted_original_song_resolutions(queries)
      queries.map do |query|
        {
          query:,
          options: candidate_original_songs(query).limit(10).map { |original_song| Admin::OriginalSongOption.for(original_song) }
        }
      end
    end

    def pasted_original_song_queries
      params.fetch(:text, '').to_s.each_line.flat_map do |line|
        pasted_original_song_queries_from_line(line)
      end.compact_blank.uniq
    end

    def pasted_original_song_queries_from_line(line)
      query = normalize_pasted_original_song_query(line)
      return [] if query.blank?

      split_pasted_original_song_query(query)
    end

    def split_pasted_original_song_query(query)
      return [query] if candidate_original_songs(query).exists?

      fragments = query.split(PASTED_ORIGINAL_SONG_DELIMITER_PATTERN)
      return [query] if fragments.map { |fragment| normalize_pasted_original_song_query(fragment) }.compact_blank.one?

      delimiters = query.scan(PASTED_ORIGINAL_SONG_DELIMITER_PATTERN)
      queries = []
      fragment_index = 0
      while fragment_index < fragments.length
        match = longest_pasted_original_song_query_match(fragments, delimiters, fragment_index)
        if match.present?
          queries << match.fetch(:query)
          fragment_index = match.fetch(:next_index)
        else
          queries << normalize_pasted_original_song_query(fragments.fetch(fragment_index))
          fragment_index += 1
        end
      end
      queries
    end

    def longest_pasted_original_song_query_match(fragments, delimiters, start_index)
      (fragments.length - 1).downto(start_index) do |end_index|
        query = joined_pasted_original_song_query(fragments, delimiters, start_index, end_index)
        return { query:, next_index: end_index + 1 } if candidate_original_songs(query).exists?
      end

      nil
    end

    def joined_pasted_original_song_query(fragments, delimiters, start_index, end_index)
      query = (start_index..end_index).each_with_object(+'') do |fragment_index, joined_query|
        joined_query << delimiters.fetch(fragment_index - 1, '') if fragment_index > start_index
        joined_query << fragments.fetch(fragment_index)
      end
      normalize_pasted_original_song_query(query)
    end

    def normalize_pasted_original_song_query(query)
      query.to_s
           .strip
           .then { |value| value.match?(/\A["'`]{3,}\z/) ? '' : value }
           .sub(/\A原曲\s*[:：]\s*/, '')
           .strip
    end

    def candidate_original_songs(query)
      exact_code_scope = original_song_base_scope.where(code: query)
      return exact_code_scope.order(:original_code, :track_number, :code) if exact_code_scope.exists?

      exact_title_scope = original_song_base_scope.where(title: query)
      return exact_title_scope.order(:original_code, :track_number, :code) if exact_title_scope.exists?

      search_original_songs(original_song_base_scope, query).order(:original_code, :track_number, :code)
    end

    def original_song_scope
      query = params.fetch(:q, '').to_s.strip
      scope = original_song_base_scope
      scope = search_original_songs(scope, query) if query.present?
      scope.order(:original_code, :track_number, :code)
    end

    def original_song_base_scope
      OriginalSong.non_duplicated.includes(:original)
    end

    def search_original_songs(scope, query)
      pattern = "%#{OriginalSong.sanitize_sql_like(query)}%"
      normalized_terms = normalized_original_song_query(query).split.flat_map do |term|
        normalized_original_song_search_terms(term)
      end
      conditions = {
        query: pattern
      }
      normalized_term_clause = normalized_terms.each_with_index.map do |term, index|
        conditions[:"normalized_term_#{index}"] = "%#{OriginalSong.sanitize_sql_like(term)}%"
        if term == '～'
          conditions[:"normalized_term_ascii_#{index}"] = '%~%'
          term_conditions = <<~SQL.squish
            (
              original_songs.title ILIKE :normalized_term_#{index} OR
              original_songs.title ILIKE :normalized_term_ascii_#{index} OR
              originals.title ILIKE :normalized_term_#{index} OR
              originals.title ILIKE :normalized_term_ascii_#{index} OR
              originals.short_title ILIKE :normalized_term_#{index} OR
              originals.short_title ILIKE :normalized_term_ascii_#{index}
            )
          SQL
          next term_conditions
        end

        <<~SQL.squish
          (
            original_songs.title ILIKE :normalized_term_#{index} OR
            originals.title ILIKE :normalized_term_#{index} OR
            originals.short_title ILIKE :normalized_term_#{index}
          )
        SQL
      end.join(' AND ')
      normalized_term_sql = normalized_term_clause.present? ? "OR (#{normalized_term_clause})" : nil

      scope.left_joins(:original).where(
        <<~SQL.squish,
          (
            original_songs.code ILIKE :query OR
            original_songs.title ILIKE :query OR
            original_songs.composer ILIKE :query OR
            originals.title ILIKE :query OR
            originals.short_title ILIKE :query
          )
          #{normalized_term_sql}
        SQL
        conditions
      )
    end

    def normalized_original_song_query(query)
      query.to_s
           .tr('　', ' ')
           .gsub(/[~〜～]/, ' ～ ')
           .squish
    end

    def normalized_original_song_search_terms(term)
      punctuation_normalized_term = term.delete('?!？！')
      return [punctuation_normalized_term] if punctuation_normalized_term.present?

      [term]
    end

    def assignments_path_after_update
      admin_track_original_song_assignments_path(
        params.permit(:album, :q, :status, :show_identifiers, :scroll, :view).to_h.compact_blank
      )
    end
  end
end
