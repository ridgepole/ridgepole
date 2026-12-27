# frozen_string_literal: true

require 'active_record/connection_adapters/abstract_mysql_adapter'

module Ridgepole
  module Ext
    module AbstractMysqlAdapter
      module GeneratedColumnDefault
        private

        # MySQL generated columns cannot have DEFAULT, but Rails' change_column always adds it.
        # cf. https://github.com/ridgepole/ridgepole/issues/482
        def add_column_options!(sql, options)
          return super unless options[:as]

          # Without a default, Rails puts NULL before AS for timestamp, which is a syntax error.
          sql << super(+'', options.except(:default)).delete_prefix(' NULL')
        end
      end
    end
  end
end

ActiveRecord::ConnectionAdapters::MySQL::SchemaCreation.prepend(Ridgepole::Ext::AbstractMysqlAdapter::GeneratedColumnDefault)
