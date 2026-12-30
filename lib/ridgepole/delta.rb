# frozen_string_literal: true

module Ridgepole
  class Delta
    SCRIPT_NAME = '<Schema>'

    RIDGEPOLE_OPTIONS = %i[
      renamed_from
    ].freeze

    def initialize(delta, options = {})
      @delta = delta
      @options = options
      @logger = Ridgepole::Logger.instance
    end

    def migrate(options = {})
      log_file = @options[:log_file]

      if log_file
        result = ActiveRecord::Migration.record_time do
          migrate0(options)
        end

        File.open(log_file, 'wb') { |f| f.puts JSON.pretty_generate(result) }
        result
      else
        migrate0(options)
      end
    end

    def script
      buf = StringIO.new
      pre_buf = StringIO.new
      post_buf = StringIO.new

      (@delta[:add] || {}).each do |table_name, attrs|
        append_create_table(table_name, attrs, buf, post_buf)
      end

      (@delta[:rename] || {}).each do |table_name, attrs|
        append_rename_table(table_name, attrs, buf)
      end

      (@delta[:change] || {}).each do |table_name, attrs|
        append_change(table_name, attrs, buf, pre_buf, post_buf)
      end

      (@delta[:delete] || {}).each do |table_name, attrs|
        append_drop_table(table_name, attrs, buf)
      end

      [
        pre_buf,
        buf,
        post_buf
      ].map { |b| b.string.strip }.join("\n\n").strip
    end

    def differ?
      !script.empty? || !delta_execute.empty?
    end

    private

    def migrate0(options = {})
      migrated = false
      out = nil

      if options[:noop]
        disable_logging_orig = ActiveRecord::Migration.disable_logging

        begin
          ActiveRecord::Migration.disable_logging = true
          buf = StringIO.new

          callback = proc do |sql|
            buf.puts sql if sql =~ /\A(CREATE|ALTER|DROP|RENAME|COMMENT)\b/i
          end

          eval_script_block = proc do
            Ridgepole::ExecuteExpander.without_operation(callback) do
              migrated = eval_script(script, options.merge(out: buf))
            end
          end

          if options[:alter_extra]
            Ridgepole::ExecuteExpander.with_alter_extra(options[:alter_extra]) do
              eval_script_block.call
            end
          else
            eval_script_block.call
          end

          out = buf.string.strip
        ensure
          ActiveRecord::Migration.disable_logging = disable_logging_orig
        end
      elsif options[:external_script]
        Ridgepole::ExecuteExpander.with_script(options[:external_script], Ridgepole::Logger.instance) do
          migrated = eval_script(script, options)
        end
      elsif options[:alter_extra]
        Ridgepole::ExecuteExpander.with_alter_extra(options[:alter_extra]) do
          migrated = eval_script(script, options)
        end
      else
        migrated = eval_script(script, options)
      end

      [migrated, out]
    end

    def eval_script(script, options = {})
      execute_count = 0

      begin
        with_pre_post_query(options) do
          ActiveRecord::Schema.new.instance_eval(script, SCRIPT_NAME, 1) unless script.empty?

          execute_count = execute_sqls(options)
        end
      rescue StandardError => e
        raise_exception(script, e)
      end

      !script.empty? || execute_count.nonzero?
    end

    def execute_sqls(options = {})
      es = @delta[:execute] || []
      out = options[:out] || $stdout
      execute_count = 0

      es.each do |exec|
        sql, cond = exec.values_at(:sql, :condition)
        executable = false

        begin
          executable = cond.nil? || cond.call(ActiveRecord::Base.connection)
        rescue StandardError => e
          errmsg = "[WARN] `#{sql}` is not executed: #{e.message}"

          errmsg = ([errmsg] + e.backtrace).join("\n\tfrom ") if @options[:debug]

          Ridgepole::Logger.instance.warn(errmsg)

          executable = false
        end

        next unless executable

        if options[:noop]
          out.puts(sql.strip_heredoc)
        else
          @logger.info(sql.strip_heredoc)
          ActiveRecord::Base.connection.execute(sql)
        end

        execute_count += 1
      end

      execute_count
    end

    def with_pre_post_query(options = {})
      out = options[:out] || $stdout

      if (pre_query = @options[:pre_query])
        if options[:noop]
          out.puts(pre_query)
        else
          ActiveRecord::Base.connection.execute(pre_query)
        end
      end

      retval = yield

      if (post_query = @options[:post_query])
        if options[:noop]
          out.puts(post_query)
        else
          ActiveRecord::Base.connection.execute(post_query)
        end
      end

      retval
    end

    def raise_exception(script, org)
      lines = script.each_line
      digit_number = (lines.count + 1).to_s.length
      err_num = detect_error_line(org)

      errmsg = lines.with_index.map do |l, i|
        line_num = i + 1
        prefix = line_num == err_num ? '* ' : '  '
        format("#{prefix}%<line_num>#{digit_number}d: %<line>s", line_num: line_num, line: l)
      end

      if err_num > 0
        from = err_num - 6
        from = 0 if from < 0
        to = err_num + 4
        errmsg = errmsg.slice(from..to)
      end

      e = RuntimeError.new(org.message + "\n" + errmsg.join)
      e.set_backtrace(org.backtrace)
      raise e
    end

    def detect_error_line(exception)
      rgx = /\A#{Regexp.escape(SCRIPT_NAME)}:(\d+):/
      line = exception.backtrace.find { |i| i =~ rgx }

      if line && (m = rgx.match(line))
        m[1].to_i
      else
        0
      end
    end

    def append_create_table(table_name, attrs, buf, post_buf)
      options = attrs[:options] || {}
      definition = attrs[:definition] || {}
      indices = attrs[:indices] || {}

      buf.puts(<<-RUBY)
create_table(#{table_name.inspect}, #{inspect_options_include_default_proc(options)}) do |t|
    RUBY

      definition.each do |column_name, column_attrs|
        column_type = column_attrs.fetch(:type)
        column_options = column_attrs[:options] || {}
        ignore_column = column_options[:ignore]
        next if ignore_column

        normalize_limit(column_type, column_options)

        buf.puts(<<-RUBY)
  t.column(#{column_name.inspect}, :#{column_type.to_s.inspect}, #{inspect_options_include_default_proc(normalize_options(column_options))})
      RUBY
      end

      # Partition indices: indices referencing auto_increment columns must be
      # inside CREATE TABLE on MySQL to avoid "must be defined as a key" error.
      # cf. https://github.com/ridgepole/ridgepole/issues/494
      if @options[:create_table_with_index]
        indices_in_create = indices
        indices_after_create = {}
      else
        indices_in_create, indices_after_create = partition_indices_for_create(definition, indices)
      end

      indices_in_create.each do |index_name, index_attrs|
        append_add_index(table_name, index_name, index_attrs, buf, true)
      end

      # PostgreSQL ignores NOT VALID on constraints defined inline in CREATE TABLE and marks them
      # validated, so add 'validate: false' check constraints via ALTER TABLE after CREATE TABLE
      # to keep them NOT VALID as declared in the DSL.
      # cf. https://github.com/rails/rails/pull/53735
      not_valid_check_constraints, check_constraints = (attrs[:check_constraints] || {}).values.partition do |check_constraint_attrs|
        check_constraint_attrs.dig(:options, :validate) == false
      end

      check_constraints.each do |check_constraint_attrs|
        append_add_check_constraint(table_name, check_constraint_attrs, buf, true)
      end

      unless (exclusion_constraints = attrs[:exclusion_constraints] || {}).empty?
        exclusion_constraints.each_value do |exclusion_constraint_attrs|
          append_add_exclusion_constraint(table_name, exclusion_constraint_attrs, buf, true)
        end
      end

      unless (unique_constraints = attrs[:unique_constraints] || {}).empty?
        unique_constraints.each_value do |unique_constraint_attrs|
          append_add_unique_constraint(table_name, unique_constraint_attrs, buf, true)
        end
      end

      buf.puts(<<-RUBY)
end
      RUBY

      unless indices_after_create.empty?
        append_change_table(table_name, buf) do
          indices_after_create.each do |index_name, index_attrs|
            append_add_index(table_name, index_name, index_attrs, buf)
          end
        end
      end

      not_valid_check_constraints.each do |check_constraint_attrs|
        append_add_check_constraint(table_name, check_constraint_attrs, buf)
      end

      unless (foreign_keys = attrs[:foreign_keys] || {}).empty?
        foreign_keys.each_value do |foreign_key_attrs|
          append_add_foreign_key(table_name, foreign_key_attrs, post_buf, @options)
        end
      end

      buf.puts
      post_buf.puts
    end

    def partition_indices_for_create(definition, indices)
      return [{}, indices] unless Ridgepole::ConnectionAdapters.mysql?

      auto_increment_columns = definition.select do |_col_name, col_attrs|
        col_attrs.dig(:options, :auto_increment)
      end.keys

      return [{}, indices] if auto_increment_columns.empty?

      in_create = {}
      after_create = {}

      indices.each do |idx_name, idx_attrs|
        columns = Array(idx_attrs[:column_name])
        if (columns & auto_increment_columns).any?
          in_create[idx_name] = idx_attrs
        else
          after_create[idx_name] = idx_attrs
        end
      end

      [in_create, after_create]
    end

    def append_rename_table(to_table_name, from_table_name, buf)
      buf.puts(<<-RUBY)
rename_table(#{from_table_name.inspect}, #{to_table_name.inspect})
    RUBY

      buf.puts
    end

    def append_drop_table(table_name, _attrs, buf)
      buf.puts(<<-RUBY)
drop_table(#{table_name.inspect})
    RUBY

      buf.puts
    end

    def append_change_table_options(table_name, table_options, buf)
      # XXX: MySQL only
      buf.puts(<<-RUBY)
execute "ALTER TABLE #{ActiveRecord::Base.connection.quote_table_name(table_name)} #{table_options.dump[1..-2]}"
    RUBY

      buf.puts
    end

    def append_change_table_raw_options(table_name, raw_table_options, table_charset, table_collation, buf)
      if raw_table_options.blank?
        # Implicit engine is InnoDB in 6.1.0
        # related: https://github.com/rails/rails/pull/39365/files#diff-868f1dccfcbed26a288bf9f3fd8a39c863a4413ab0075e12b6805d9798f556d1R441
        raw_table_options = +'ENGINE=InnoDB'
      end

      raw_table_options << " DEFAULT CHARSET=#{table_charset}" if table_charset
      raw_table_options << " COLLATE=#{table_collation}" if table_collation

      append_change_table_options(table_name, raw_table_options, buf)
    end

    def append_change_table_comment(table_name, table_comment, buf)
      if Ridgepole::ConnectionAdapters.postgresql?
        buf.puts(<<-RUBY)
change_table_comment(#{table_name.inspect}, #{table_comment.inspect})
        RUBY
      else
        comment_literal = "COMMENT=#{ActiveRecord::Base.connection.quote(table_comment)}"
        append_change_table_options(table_name, comment_literal, buf)
      end
    end

    def append_change(table_name, attrs, buf, pre_buf, post_buf)
      definition = attrs[:definition] || {}
      primary_key_definition = attrs[:primary_key_definition] || {}
      indices = attrs[:indices] || {}
      foreign_keys = attrs[:foreign_keys] || {}
      check_constraints = attrs[:check_constraints] || {}
      exclusion_constraints = attrs[:exclusion_constraints] || {}
      unique_constraints = attrs[:unique_constraints] || {}
      table_options = attrs[:table_options]
      table_charset = attrs[:table_charset]
      table_collation = attrs[:table_collation]
      table_comment = attrs[:table_comment]
      column_comments = attrs[:column_comments] || {}

      if !definition.empty? || !indices.empty? || !primary_key_definition.empty?
        with_bulk_change(attrs[:bulk_change]) do
          append_change_table(table_name, buf) do
            append_delete_indices(table_name, indices, buf)
            append_change_definition(table_name, definition, buf)
            append_change_definition(table_name, primary_key_definition, buf)
            append_rename_indices(table_name, indices, buf)
            append_add_indices(table_name, indices, buf)
          end
        end
      end

      append_change_foreign_keys(table_name, foreign_keys, pre_buf, post_buf, @options) unless foreign_keys.empty?
      append_change_check_constraints(table_name, check_constraints, pre_buf, post_buf) unless check_constraints.empty?
      append_change_exclusion_constraints(table_name, exclusion_constraints, pre_buf, post_buf) unless exclusion_constraints.empty?
      append_change_unique_constraints(table_name, unique_constraints, pre_buf, post_buf) unless unique_constraints.empty?

      if table_options || table_charset || table_collation
        append_change_table_raw_options(table_name, table_options, table_charset, table_collation,
                                        buf)
      end

      append_change_table_comment(table_name, table_comment, buf) if table_comment
      append_change_column_comments(table_name, column_comments, buf) unless column_comments.empty?

      buf.puts
      pre_buf.puts
      post_buf.puts
    end

    def append_change_column_comments(table_name, column_comments, buf)
      column_comments.each do |column_name, comment|
        buf.puts(<<-RUBY)
change_column_comment(#{table_name.inspect}, #{column_name.inspect}, #{comment.inspect})
        RUBY
      end
    end

    def with_bulk_change(bulk_change)
      options_orig = @options
      @options = @options.merge(bulk_change: true) if bulk_change
      yield
    ensure
      @options = options_orig
    end

    def append_change_table(table_name, buf)
      buf.puts "change_table(#{table_name.inspect}, bulk: true) do |t|" if @options[:bulk_change]
      yield
      buf.puts 'end' if @options[:bulk_change]
    end

    def append_change_definition(table_name, delta, buf)
      (delta[:add] || {}).each do |column_name, attrs|
        append_add_column(table_name, column_name, attrs, buf)
      end

      (delta[:rename] || {}).each do |column_name, attrs|
        append_rename_column(table_name, column_name, attrs, buf)
      end

      (delta[:change] || {}).each do |column_name, attrs|
        append_change_column(table_name, column_name, attrs, buf)
      end

      (delta[:change_null] || {}).each do |column_name, null|
        append_change_column_null(table_name, column_name, null, buf)
      end

      (delta[:delete] || {}).each do |column_name, attrs|
        append_remove_column(table_name, column_name, attrs, buf)
      end
    end

    def append_add_column(table_name, column_name, attrs, buf)
      type = attrs.fetch(:type)
      options = attrs[:options] || {}
      normalize_limit(type, options)

      if @options[:bulk_change]
        buf.puts(<<-RUBY)
  t.column(#{column_name.inspect}, #{type.inspect}, #{inspect_options_include_default_proc(options)})
      RUBY
      else
        buf.puts(<<-RUBY)
add_column(#{table_name.inspect}, #{column_name.inspect}, #{type.inspect}, #{inspect_options_include_default_proc(options)})
      RUBY
      end
    end

    def append_rename_column(table_name, to_column_name, from_column_name, buf)
      if @options[:bulk_change]
        buf.puts(<<-RUBY)
  t.rename(#{from_column_name.inspect}, #{to_column_name.inspect})
      RUBY
      else
        buf.puts(<<-RUBY)
rename_column(#{table_name.inspect}, #{from_column_name.inspect}, #{to_column_name.inspect})
      RUBY
      end
    end

    def append_change_column(table_name, column_name, attrs, buf)
      type = attrs.fetch(:type)
      options = attrs[:options] || {}

      # `change_column` keeps the current comment if it isn't specified
      options = options.except(:comment) if @options[:skip_column_comment_change]

      # Fix for https://github.com/rails/rails/commit/7f0567b43b73b1bd1a16bfac9cd32fcbf1321b51
      if Ridgepole::ConnectionAdapters.mysql?
        options[:comment] = nil if !options.key?(:comment) && !@options[:skip_column_comment_change]

        # Generated/virtual columns cannot have DEFAULT values in MySQL.
        # cf. https://github.com/ridgepole/ridgepole/issues/482
        if type == :virtual
          options.delete(:default)
          options.delete(:unsigned)
        end
      end

      if @options[:bulk_change]
        buf.puts(<<-RUBY)
  t.change(#{column_name.inspect}, #{type.inspect}, #{inspect_options_include_default_proc(options)})
      RUBY
      else
        buf.puts(<<-RUBY)
change_column(#{table_name.inspect}, #{column_name.inspect}, #{type.inspect}, #{inspect_options_include_default_proc(options)})
      RUBY
      end
    end

    def append_change_column_null(table_name, column_name, null, buf)
      if @options[:bulk_change]
        buf.puts(<<-RUBY)
  t.change_null(#{column_name.inspect}, #{null.inspect})
      RUBY
      else
        buf.puts(<<-RUBY)
change_column_null(#{table_name.inspect}, #{column_name.inspect}, #{null.inspect})
      RUBY
      end
    end

    def append_remove_column(table_name, column_name, _attrs, buf)
      if @options[:bulk_change]
        buf.puts(<<-RUBY)
  t.remove(#{column_name.inspect})
      RUBY
      else
        buf.puts(<<-RUBY)
remove_column(#{table_name.inspect}, #{column_name.inspect})
      RUBY
      end
    end

    def append_add_indices(table_name, delta, buf)
      (delta[:add] || {}).each do |index_name, attrs|
        append_add_index(table_name, index_name, attrs, buf)
      end
    end

    def append_rename_indices(table_name, delta, buf)
      (delta[:rename] || {}).each do |from_index_name, to_index_name|
        append_rename_index(table_name, from_index_name, to_index_name, buf)
      end
    end

    def append_delete_indices(table_name, delta, buf)
      (delta[:delete] || {}).each do |index_name, attrs|
        append_remove_index(table_name, index_name, attrs, buf)
      end
    end

    def append_add_index(table_name, _index_name, attrs, buf, force_bulk_change = false)
      column_name = attrs.fetch(:column_name)
      options = attrs[:options] || {}
      ignore_index = options[:ignore]
      return if ignore_index

      if force_bulk_change || @options[:bulk_change]
        buf.puts(<<-RUBY)
  t.index(#{column_name.inspect}, **#{options.inspect})
      RUBY
      else
        buf.puts(<<-RUBY)
add_index(#{table_name.inspect}, #{column_name.inspect}, **#{options.inspect})
      RUBY
      end
    end

    def append_rename_index(table_name, from_index_name, to_index_name, buf)
      if @options[:bulk_change]
        buf.puts(<<-RUBY)
  t.rename_index(#{from_index_name.inspect}, #{to_index_name.inspect})
      RUBY
      else
        buf.puts(<<-RUBY)
rename_index(#{table_name.inspect}, #{from_index_name.inspect}, #{to_index_name.inspect})
      RUBY
      end
    end

    def append_remove_index(table_name, _index_name, attrs, buf)
      column_name = attrs.fetch(:column_name)
      options = attrs[:options] || {}
      target =
        if options[:name]
          "name: #{options[:name].inspect}"
        else
          column_name.inspect
        end

      if @options[:bulk_change]
        buf.puts(<<-RUBY)
  t.remove_index(#{target})
      RUBY
      else
        buf.puts(<<-RUBY)
remove_index(#{table_name.inspect}, #{target})
      RUBY
      end
    end

    def append_change_foreign_keys(table_name, delta, pre_buf, post_buf, options)
      (delta[:delete] || {}).each_value do |attrs|
        append_remove_foreign_key(table_name, attrs, pre_buf, options)
      end

      (delta[:add] || {}).each_value do |attrs|
        append_add_foreign_key(table_name, attrs, post_buf, options)
      end

      (delta[:validate] || {}).each_value do |attrs|
        append_validate_foreign_key(table_name, attrs, post_buf)
      end
    end

    def append_add_foreign_key(table_name, attrs, buf, _options)
      to_table = attrs.fetch(:to_table)
      attrs_options = attrs[:options] || {}

      buf.puts(<<-RUBY)
add_foreign_key(#{table_name.inspect}, #{to_table.inspect}, **#{attrs_options.inspect})
    RUBY
    end

    def append_remove_foreign_key(table_name, attrs, buf, _options)
      attrs_options = attrs[:options] || {}
      fk_name = attrs_options[:name]
      fk_column = attrs_options[:column]

      target = if fk_name
                 "name: #{fk_name.inspect}"
               elsif fk_column
                 "#{attrs.fetch(:to_table).inspect}, column: #{fk_column.inspect}"
               else
                 attrs.fetch(:to_table).inspect
               end

      buf.puts(<<-RUBY)
remove_foreign_key(#{table_name.inspect}, #{target})
    RUBY
    end

    def append_validate_foreign_key(table_name, attrs, buf)
      attrs_options = attrs[:options] || {}
      fk_name = attrs_options[:name]
      fk_column = attrs_options[:column]

      target = if fk_name
                 "name: #{fk_name.inspect}"
               elsif fk_column
                 "#{attrs.fetch(:to_table).inspect}, column: #{fk_column.inspect}"
               else
                 attrs.fetch(:to_table).inspect
               end

      buf.puts(<<-RUBY)
validate_foreign_key(#{table_name.inspect}, #{target})
      RUBY
    end

    def append_change_check_constraints(table_name, delta, pre_buf, post_buf)
      (delta[:delete] || {}).each_value do |attrs|
        append_remove_check_constraint(table_name, attrs, pre_buf)
      end

      (delta[:add] || {}).each_value do |attrs|
        append_add_check_constraint(table_name, attrs, post_buf)
      end

      (delta[:validate] || {}).each_value do |attrs|
        append_validate_check_constraint(table_name, attrs, post_buf)
      end
    end

    def append_add_check_constraint(table_name, attrs, buf, force_bulk_change = false)
      expression = attrs.fetch(:expression)
      attrs_options = attrs[:options] || {}

      if force_bulk_change
        buf.puts(<<-RUBY)
  t.check_constraint(#{expression.inspect}, **#{attrs_options.inspect})
        RUBY
      else
        buf.puts(<<-RUBY)
add_check_constraint(#{table_name.inspect}, #{expression.inspect}, **#{attrs_options.inspect})
        RUBY
      end
    end

    def append_remove_check_constraint(table_name, attrs, buf)
      expression = attrs.fetch(:expression)
      attrs_options = attrs[:options] || {}

      buf.puts(<<-RUBY)
remove_check_constraint(#{table_name.inspect}, #{expression.inspect}, **#{attrs_options.inspect})
      RUBY
    end

    def append_validate_check_constraint(table_name, attrs, buf)
      attrs_options = attrs[:options] || {}
      name = attrs_options[:name]

      buf.puts(<<-RUBY)
validate_check_constraint(#{table_name.inspect}, name: #{name.inspect})
      RUBY
    end

    def append_change_exclusion_constraints(table_name, delta, pre_buf, post_buf)
      (delta[:delete] || {}).each_value do |attrs|
        append_remove_exclusion_constraint(table_name, attrs, pre_buf)
      end

      (delta[:add] || {}).each_value do |attrs|
        append_add_exclusion_constraint(table_name, attrs, post_buf)
      end
    end

    def append_add_exclusion_constraint(table_name, attrs, buf, force_bulk_change = false)
      expression = attrs.fetch(:expression)
      attrs_options = attrs[:options] || {}

      if force_bulk_change
        buf.puts(<<-RUBY)
  t.exclusion_constraint(#{expression.inspect}, **#{attrs_options.inspect})
        RUBY
      else
        buf.puts(<<-RUBY)
add_exclusion_constraint(#{table_name.inspect}, #{expression.inspect}, **#{attrs_options.inspect})
        RUBY
      end
    end

    def append_remove_exclusion_constraint(table_name, attrs, buf)
      expression = attrs.fetch(:expression)
      attrs_options = attrs[:options] || {}

      buf.puts(<<-RUBY)
remove_exclusion_constraint(#{table_name.inspect}, #{expression.inspect}, **#{attrs_options.inspect})
      RUBY
    end

    def append_change_unique_constraints(table_name, delta, pre_buf, post_buf)
      (delta[:delete] || {}).each_value do |attrs|
        append_remove_unique_constraint(table_name, attrs, pre_buf)
      end

      (delta[:add] || {}).each_value do |attrs|
        append_add_unique_constraint(table_name, attrs, post_buf)
      end
    end

    def append_add_unique_constraint(table_name, attrs, buf, force_bulk_change = false)
      column_name = attrs.fetch(:column_name)
      attrs_options = attrs[:options] || {}

      if force_bulk_change
        buf.puts(<<-RUBY)
  t.unique_constraint(#{column_name.inspect}, **#{attrs_options.inspect})
        RUBY
      else
        buf.puts(<<-RUBY)
add_unique_constraint(#{table_name.inspect}, #{column_name.inspect}, **#{attrs_options.inspect})
        RUBY
      end
    end

    def append_remove_unique_constraint(table_name, attrs, buf)
      column_name = attrs.fetch(:column_name)
      attrs_options = attrs[:options] || {}

      buf.puts(<<-RUBY)
remove_unique_constraint(#{table_name.inspect}, #{column_name.inspect}, **#{attrs_options.inspect})
      RUBY
    end

    def delta_execute
      @delta[:execute] || []
    end

    def normalize_limit(column_type, column_options)
      default_limit = Ridgepole::DefaultsLimit.default_limit(column_type, @options)
      column_options[:limit] ||= default_limit if default_limit
    end

    def normalize_options(options)
      opts = options.dup
      RIDGEPOLE_OPTIONS.each { opts.delete(_1) }
      opts
    end

    def inspect_options_include_default_proc(options)
      options = options.dup

      kwargs =
        if options[:default].is_a?(Proc)
          proc_default = options.delete(:default)
          proc_default = ":default=>proc{#{proc_default.call.inspect}}"
          options_inspect = options.inspect
          options_inspect.sub!(/\}\z/, '')
          options_inspect << ', ' if options_inspect !~ /\{\z/
          options_inspect << proc_default << '}'
          options_inspect
        else
          options.inspect
        end
      "**#{kwargs}"
    end
  end
end
