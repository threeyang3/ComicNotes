# Random access data source

CBZ parsing consumes `RandomAccessDataSource`. The local adapter is the only
implementation in this milestone; remote adapters can later provide range
reads without changing the document engine.
