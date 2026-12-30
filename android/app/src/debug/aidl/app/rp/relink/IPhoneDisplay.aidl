package app.rp.relink;

interface IPhoneDisplay {
    String resolveLauncher(String target) = 0;
    boolean valid() = 1;
    void launchState(String state) = 2;
}
