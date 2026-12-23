WITH m991 AS (
  SELECT instance_id,
         ord,
         string_agg('$' || sf || ' ' || content, ' ' ORDER BY sf) AS marc_991
  FROM folio_source_record.marc__t
  WHERE field = '991'
  GROUP BY instance_id, ord
)
SELECT m.marc_991,
       ihi.title,
       (SELECT string_agg(ii.identifier, '; ' ORDER BY ii.identifier_ordinality)
          FROM folio_derived.instance_identifiers ii
         WHERE ii.instance_id = ihi.instance_id
           AND ii.identifier_type_name = 'ISBN')       AS isbn,
       ie.barcode,
       (SELECT string_agg(s.subjects, '; ' ORDER BY s.subjects_ordinality)
          FROM folio_derived.instance_subjects s
         WHERE s.instance_id = ihi.instance_id)        AS subjects,
       concat_ws(' ', ie.effective_call_number_prefix,
                      ie.effective_call_number,
                      ie.effective_call_number_suffix) AS call_number
FROM m991 m
JOIN folio_derived.items_holdings_instances ihi
  ON ihi.instance_id = m.instance_id
LEFT JOIN folio_derived.item_ext ie
  ON ie.item_id = ihi.item_id
ORDER BY m.marc_991, ihi.title
LIMIT 1000;  -- quite el LIMIT cuando valide el resultado
