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
          # Move it to the end, as MySQL 8.0 needs it for a nullable timestamp if explicit_defaults_for_timestamp is off.
          definition = super(+'', options.except(:default))
          definition = "#{definition.delete_prefix(' NULL')} NULL" if definition.start_with?(' NULL')
          sql << definition
        end
      end
    end
  end
end

ActiveRecord::ConnectionAdapters::MySQL::SchemaCreation.prepend(Ridgepole::Ext::AbstractMysqlAdapter::GeneratedColumnDefault)
