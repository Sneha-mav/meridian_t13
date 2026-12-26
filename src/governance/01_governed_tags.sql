-- Phase 4,
-- A governed tag has a fixed list of allowed values, so nobody can invent a new spelling.


CREATE GOVERNED TAG sensitivity
  DESCRIPTION 'How carefully the data must be handled'
  VALUES ('internal', 'confidential');

CREATE GOVERNED TAG pii_type
  DESCRIPTION 'What kind of sensitive data the column holds'
  VALUES ('contact', 'financial');

CREATE GOVERNED TAG medallion_layer
  DESCRIPTION 'Which layer of the lakehouse the schema belongs to'
  VALUES ('landing', 'bronze', 'silver', 'gold', 'support');
