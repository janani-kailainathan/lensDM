-- Whether someone is who the viewer hopes to meet. Only a mark in the app: it
-- hides nobody. A community that is not filled in fits only "any".
CREATE FUNCTION fits_preferences(viewer UUID, target UUID) RETURNS BOOLEAN
LANGUAGE sql STABLE AS $$
    SELECT EXISTS (
        SELECT 1
        FROM partner_preferences pr
        JOIN profiles p ON p.id = target
        JOIN profile_details d ON d.profile_id = p.id
        WHERE pr.profile_id = viewer AND viewer <> target
          AND d.gender = CASE pr.seeking WHEN 'bride' THEN 'female' ELSE 'male' END
          AND date_part('year', age((NOW() AT TIME ZONE 'Asia/Colombo')::date, p.date_of_birth)) BETWEEN pr.min_age AND pr.max_age
          AND (cardinality(pr.communities) = 0
               OR EXISTS (SELECT 1 FROM unnest(pr.communities) c WHERE lower(c) = lower(d.community))))
$$;
