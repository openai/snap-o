# Keep the integration call sites reachable in minified consumer APKs.
-keep,allowoptimization class com.example.consumer.ConsumerKt { public static *** *(...); }
