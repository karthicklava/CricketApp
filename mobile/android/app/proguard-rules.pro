# Firebase discovers component registrars by class name and invokes their
# no-argument constructors reflectively. Keep the constructors in R8 release
# builds, including registrars from transitive Firebase SDK dependencies.
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    public <init>();
}
